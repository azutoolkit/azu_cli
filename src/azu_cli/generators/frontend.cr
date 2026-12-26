require "file_utils"

module AzuCLI
  module Generate
    # The files of a Vite frontend (`azu new --frontend vite|inertia-react|inertia-vue|inertia-svelte`): the
    # build configuration, the entry and, for Inertia, the client app, its first page and the root template.
    # The project generator writes the Crystal side; this class owns everything node reads.
    class Frontend
      DEFAULT = "tailwind"
      KINDS   = [DEFAULT, "vite", "inertia-react", "inertia-vue", "inertia-svelte"]

      # Exact versions, as in the default project's package.json: `npm install` writes the lock file.
      BASE_PACKAGES = {"vite" => "8.4.4", "@tailwindcss/vite" => "4.3.5", "tailwindcss" => "4.3.5", "daisyui" => "5.8.3"}
      PACKAGES      = {
        "react"  => {"@inertiajs/react" => "3.11.0", "react" => "19.3.1", "react-dom" => "19.3.1", "@vitejs/plugin-react" => "6.3.1"},
        "vue"    => {"@inertiajs/vue3" => "3.11.0", "vue" => "3.5.47", "@vitejs/plugin-vue" => "6.1.1"},
        "svelte" => {"@inertiajs/svelte" => "3.11.0", "svelte" => "5.61.1", "@sveltejs/vite-plugin-svelte" => "7.3.3"},
      }
      PLUGINS = {
        "react"  => {"import react from \"@vitejs/plugin-react\"", "react()"},
        "vue"    => {"import vue from \"@vitejs/plugin-vue\"", "vue()"},
        "svelte" => {"import { svelte } from \"@sveltejs/vite-plugin-svelte\"", "svelte()"},
      }
      PAGE_EXTENSIONS = {"react" => "jsx", "vue" => "vue", "svelte" => "svelte"}

      getter kind : String
      getter module_name : String

      def initialize(@kind : String, @module_name : String)
        raise ArgumentError.new("Unknown frontend '#{@kind}'. Choose one of: #{KINDS.join(", ")}.") unless KINDS.includes?(@kind)
        raise ArgumentError.new("Invalid module name '#{@module_name}'") unless @module_name.matches?(/\A[A-Z][A-Za-z0-9_]*(::[A-Z][A-Za-z0-9_]*)*\z/)
      end

      def vite? : Bool
        @kind != DEFAULT
      end

      # react, vue or svelte; nil without Inertia
      def framework : String?
        @kind.lchop?("inertia-")
      end

      def inertia? : Bool
        !framework.nil?
      end

      # The file Vite builds and `vite_tags` names.
      def entry : String
        framework == "react" ? "frontend/app.jsx" : "frontend/app.js"
      end

      # What the Jinja layout loads. With Inertia the client app mounts only on its root template, so the
      # server-rendered pages (scaffolds, authentication) take the style sheet alone.
      def layout_entry : String
        inertia? ? "frontend/app.css" : entry
      end

      # Vite's build inputs: every file a template names in `vite_tags`.
      def inputs : Array(String)
        [entry, layout_entry].uniq
      end

      def page_extension : String?
        framework.try { |name| PAGE_EXTENSIONS[name] }
      end

      # path => content, relative to the project.
      def files : Hash(String, String)
        files = {} of String => String
        return files unless vite?
        files["package.json"] = package_json
        files["vite.config.js"] = vite_config
        files[entry] = entry_source
        if name = framework
          files["frontend/pages/Welcome/Index.#{PAGE_EXTENSIONS[name]}"] = welcome_page(name)
          files["public/templates/app.jinja"] = root_template(name)
        end
        files
      end

      # Writes the files into *directory* (a freshly generated project) and returns their paths.
      def render(directory : String) : Array(String)
        return [] of String unless vite?
        files.map do |path, content|
          target = File.join(directory, path)
          FileUtils.mkdir_p(File.dirname(target))
          File.write(target, content)
          path
        end.tap do
          ignore_build_output(directory)
          scan_frontend_sources(directory)
        end
      end

      private def ignore_build_output(directory : String) : Nil
        path = File.join(directory, ".gitignore")
        return unless File.exists?(path)
        File.write(path, File.read(path).rstrip + "\n# Vite: the dev server's address and the production build\n/public/hot\n/public/build/\n")
      end

      # Tailwind reads only the sources frontend/app.css names: the client pages are one of them.
      private def scan_frontend_sources(directory : String) : Nil
        path = File.join(directory, "frontend/app.css")
        return unless inertia? && File.exists?(path)
        css = File.read(path)
        marker = %(@source "./generator-classes.txt";)
        return if !css.includes?(marker) || css.includes?(%(@source "./pages";))
        File.write(path, css.sub(marker, %(#{marker}\n@source "./pages";)))
      end

      private def packages : Hash(String, String)
        packages = BASE_PACKAGES.dup
        framework.try { |name| packages.merge!(PACKAGES[name]) }
        packages
      end

      private def package_json : String
        JSON.build(indent: "  ") do |json|
          json.object do
            json.field "name", "azu-app-ui"
            json.field "private", true
            json.field "version", "1.0.0"
            json.field "type", "module"
            json.field "scripts" do
              json.object do
                json.field "dev", "vite"
                json.field "build", "vite build"
              end
            end
            json.field "devDependencies" do
              json.object { packages.to_a.sort_by!(&.first).each { |name, version| json.field name, version } }
            end
          end
        end + "\n"
      end

      private def vite_config : String
        plugin = framework.try { |name| PLUGINS[name] }
        <<-JS
          import { defineConfig } from "vite"
          import tailwindcss from "@tailwindcss/vite"
          #{plugin ? plugin[0] + "\n" : ""}import fs from "node:fs"
          import path from "node:path"

          // While `vite` runs this file holds its address: the app (azu/vite) then loads assets from the dev
          // server, with hot module replacement. Without it the app reads the build in public/build.
          const hotFile = "public/hot"

          const azu = () => ({
            name: "azu",
            configureServer(server) {
              server.httpServer?.once("listening", () => {
                fs.writeFileSync(hotFile, `http://localhost:${server.httpServer.address().port}`)
              })
              const clean = () => fs.rmSync(hotFile, { force: true })
              process.on("exit", clean)
              for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit())
            },
          })

          // No page is in these. The shards in lib link back to it, so watching them costs seconds of every start.
          const unwatched = ["lib", "bin", "src-tauri"].map(folder => path.resolve(folder))
          const ignored = file => unwatched.some(folder => file === folder || file.startsWith(folder + path.sep))

          export default defineConfig({
            plugins: [azu(), tailwindcss()#{plugin ? ", " + plugin[1] : ""}],
            publicDir: false,
            server: { watch: { ignored } },
            build: {
              outDir: "public/build",
              manifest: true,
              rollupOptions: { input: #{inputs.to_json} },
            },
          })

          JS
      end

      private def entry_source : String
        case framework
        when "react"  then react_entry
        when "vue"    then vue_entry
        when "svelte" then svelte_entry
        else               %(import "./app.css"\n)
        end
      end

      # The CSRF cookie is HttpOnly, so the token the client sends with every write comes from the page's meta tag.
      private def csrf_header : String
        <<-JS
          const csrf = document.querySelector('meta[name="csrf-token"]')?.content
          router.on("before", event => {
            if (csrf) event.detail.visit.headers["X-CSRF-TOKEN"] = csrf
          })
          JS
      end

      private def react_entry : String
        <<-JS
          import "./app.css"
          import { createInertiaApp, router } from "@inertiajs/react"
          import { createRoot } from "react-dom/client"

          #{csrf_header}

          createInertiaApp({
            resolve: name => {
              const pages = import.meta.glob("./pages/**/*.jsx", { eager: true })
              return pages[`./pages/${name}.jsx`]
            },
            setup({ el, App, props }) {
              createRoot(el).render(<App {...props} />)
            },
          })

          JS
      end

      private def vue_entry : String
        <<-JS
          import "./app.css"
          import { createApp, h } from "vue"
          import { createInertiaApp, router } from "@inertiajs/vue3"

          #{csrf_header}

          createInertiaApp({
            resolve: name => {
              const pages = import.meta.glob("./pages/**/*.vue", { eager: true })
              return pages[`./pages/${name}.vue`]
            },
            setup({ el, App, props, plugin }) {
              createApp({ render: () => h(App, props) }).use(plugin).mount(el)
            },
          })

          JS
      end

      private def svelte_entry : String
        <<-JS
          import "./app.css"
          import { mount } from "svelte"
          import { createInertiaApp, router } from "@inertiajs/svelte"

          #{csrf_header}

          createInertiaApp({
            resolve: name => {
              const pages = import.meta.glob("./pages/**/*.svelte", { eager: true })
              return pages[`./pages/${name}.svelte`]
            },
            setup({ el, App, props }) {
              mount(App, { target: el, props })
            },
          })

          JS
      end

      private def welcome_page(framework : String) : String
        case framework
        when "react"
          <<-JSX
            export default function Index({ project, azu_version, crystal_version, environment }) {
              return (
                <main className="mx-auto max-w-2xl px-6 py-16">
                  <h1 className="text-4xl font-bold">{project}</h1>
                  <p className="mt-4 text-base-content/70">
                    This page is frontend/pages/Welcome/Index.jsx. Its props come from Welcome::IndexEndpoint.
                  </p>
                  <dl className="mt-8 grid grid-cols-2 gap-2 text-sm">
                    <dt>Azu</dt><dd>{azu_version}</dd>
                    <dt>Crystal</dt><dd>{crystal_version}</dd>
                    <dt>Environment</dt><dd>{environment}</dd>
                  </dl>
                </main>
              )
            }

            JSX
        when "vue"
          <<-VUE
            <script setup>
            defineProps({ project: String, azu_version: String, crystal_version: String, environment: String })
            </script>

            <template>
              <main class="mx-auto max-w-2xl px-6 py-16">
                <h1 class="text-4xl font-bold">{{ project }}</h1>
                <p class="mt-4 text-base-content/70">
                  This page is frontend/pages/Welcome/Index.vue. Its props come from Welcome::IndexEndpoint.
                </p>
                <dl class="mt-8 grid grid-cols-2 gap-2 text-sm">
                  <dt>Azu</dt><dd>{{ azu_version }}</dd>
                  <dt>Crystal</dt><dd>{{ crystal_version }}</dd>
                  <dt>Environment</dt><dd>{{ environment }}</dd>
                </dl>
              </main>
            </template>

            VUE
        else
          <<-SVELTE
            <script>
              let { project, azu_version, crystal_version, environment } = $props()
            </script>

            <main class="mx-auto max-w-2xl px-6 py-16">
              <h1 class="text-4xl font-bold">{project}</h1>
              <p class="mt-4 text-base-content/70">
                This page is frontend/pages/Welcome/Index.svelte. Its props come from Welcome::IndexEndpoint.
              </p>
              <dl class="mt-8 grid grid-cols-2 gap-2 text-sm">
                <dt>Azu</dt><dd>{azu_version}</dd>
                <dt>Crystal</dt><dd>{crystal_version}</dd>
                <dt>Environment</dt><dd>{environment}</dd>
              </dl>
            </main>

            SVELTE
        end
      end

      # The page a first visit gets: Inertia mounts the client app on `inertia_root`.
      private def root_template(framework : String) : String
        refresh = framework == "react" ? "  {{ vite_react_refresh() }}\n" : ""
        <<-JINJA
          <!doctype html>
          <html lang="en">
          <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="color-scheme" content="light dark">
            <title>#{@module_name}</title>
            <link rel="icon" href="/assets/favicon.svg" type="image/svg+xml">
            <script src="/assets/theme.js"></script>
            {{ csrf_meta() }}
          #{refresh}  {{ vite_tags("#{entry}") }}
          </head>
          <body class="min-h-screen bg-base-200 text-base-content antialiased">
            {{ inertia_root }}
          </body>
          </html>

          JINJA
      end
    end
  end
end
