require "../../spec_helper"
require "file_utils"

private def with_project(frontend : String, type : String = "web", docker : Bool = false, &)
  dir = File.join(Dir.tempdir, "azu_frontend_#{Process.pid}_#{Random.rand(1_000_000)}")
  generator = AzuCLI::Generate::Project.new("shop", "Shop", "A", "a@example.com", project_type: type,
    docker_support: docker, frontend: frontend)
  generator.render(dir, force: true, interactive: false, list: false, color: false)
  generator.render_frontend(dir)
  yield dir, generator
ensure
  FileUtils.rm_rf(dir) if dir
end

private def read(dir : String, path : String) : String
  File.read(File.join(dir, path))
end

describe AzuCLI::Generate::Frontend do
  it "refuses a frontend it does not know and a module name that is not one" do
    expect_raises(ArgumentError, /Unknown frontend 'angular'/) { AzuCLI::Generate::Frontend.new("angular", "Shop") }
    expect_raises(ArgumentError, /Invalid module name/) { AzuCLI::Generate::Frontend.new("vite", %(Shop"}</title>)) }
  end

  it "writes nothing for the default frontend, and the project is the one it always was" do
    AzuCLI::Generate::Frontend.new("tailwind", "Shop").files.should be_empty
    with_project("tailwind") do |dir|
      File.exists?(File.join(dir, "vite.config.js")).should be_false
      File.exists?(File.join(dir, "public/assets/app.css")).should be_true
      read(dir, "package.json").should contain("build:css")
      read(dir, "public/templates/app_layout.jinja").should contain(%(<link rel="stylesheet" href="/assets/app.css">))
      read(dir, "src/shop.cr").should_not contain("azu/vite")
      read(dir, "shard.yml").should contain(%(version: "#{AzuCLI::Generate::Project::AZU_VERSION}"))
      read(dir, ".env.example").should_not contain("INERTIA_SECRET")
    end
  end

  it "makes a Vite project: build configuration, entry, tags in the layout, ignored build output" do
    with_project("vite") do |dir|
      config = read(dir, "vite.config.js")
      config.should contain(%(["lib", "bin", "src-tauri"])) # shards link back to lib: watching it takes seconds
      config.should contain(%(plugins: [azu(), tailwindcss()],))
      config.should contain(%(input: ["frontend/app.js"]))
      read(dir, "frontend/app.js").should eq %(import "./app.css"\n)

      package = JSON.parse(read(dir, "package.json"))
      package["type"].should eq "module"
      package["scripts"]["build"].should eq "vite build"
      package["devDependencies"].as_h.keys.should eq %w(@tailwindcss/vite daisyui tailwindcss vite)

      File.exists?(File.join(dir, "package-lock.json")).should be_false
      File.exists?(File.join(dir, "public/assets/app.css")).should be_false
      read(dir, "public/templates/app_layout.jinja").should contain(%({{ vite_tags("frontend/app.js") }}))
      read(dir, "public/templates/app_layout.jinja").should_not contain("/assets/app.css")
      read(dir, ".gitignore").should contain("/public/hot\n/public/build/\n")

      app = read(dir, "src/shop.cr")
      app.should contain(%(require "azu/vite"))
      app.should contain(%(c.vite.entrypoints = ["frontend/app.js"]))
      app.should_not contain("azu/inertia")
      read(dir, "shard.yml").should contain(%(version: "#{AzuCLI::Generate::Project::AZU_VERSION}"))
      # the Jinja welcome page stays
      File.exists?(File.join(dir, "src/pages/welcome/index_page.cr")).should be_true
      File.exists?(File.join(dir, "src/pages/welcome/index_props.cr")).should be_false
    end
  end

  {"react" => "jsx", "vue" => "vue", "svelte" => "svelte"}.each do |framework, extension|
    it "makes an Inertia #{framework} project: client app, page component, root template, typed props" do
      with_project("inertia-#{framework}") do |dir, generator|
        entry = generator.frontend.entry
        entry.should eq(framework == "react" ? "frontend/app.jsx" : "frontend/app.js")
        client = read(dir, entry)
        client.should contain("createInertiaApp")
        client.should contain(%(event.detail.visit.headers["X-CSRF-TOKEN"] = csrf))
        client.should contain("./pages/**/*.#{extension}")
        File.exists?(File.join(dir, "frontend/pages/Welcome/Index.#{extension}")).should be_true
        JSON.parse(read(dir, "package.json"))["devDependencies"].as_h.keys.any?(&.starts_with?("@inertiajs/")).should be_true
        read(dir, "vite.config.js").should contain(%(input: ["#{entry}","frontend/app.css"]))
        read(dir, "frontend/app.css").should contain(%(@source "./pages";))

        root = read(dir, "public/templates/app.jinja")
        root.should contain("{{ csrf_meta() }}")
        root.should contain(%({{ vite_tags("#{entry}") }}))
        root.should contain("{{ inertia_root }}")
        root.includes?("vite_react_refresh").should eq(framework == "react")
        # server-rendered pages (scaffolds, authentication) take the style sheet, not the client app
        read(dir, "public/templates/app_layout.jinja").should contain(%({{ vite_tags("frontend/app.css") }}))

        app = read(dir, "src/shop.cr")
        app.should contain(%(require "azu/inertia"))
        app.should contain("Azu::Inertia::Handler.new,")
        app.should contain(%(c.inertia.template_data { |context| {"csrf_token" => Azu::Handler::CSRF.token(context)} }))
        app.index("Azu::Handler::Rescuer.new").not_nil!.should be < app.index("Azu::Inertia::Handler.new").not_nil!

        endpoint = read(dir, "src/endpoints/welcome/index_endpoint.cr")
        endpoint.should contain("include Azu::Endpoint(Welcome::IndexRequest, Azu::Inertia::Response(Welcome::IndexProps))")
        endpoint.should contain(%(Azu::Inertia.render "Welcome/Index", Welcome::IndexProps.new))
        read(dir, "src/pages/welcome/index_props.cr").should contain("include JSON::Serializable")
        File.exists?(File.join(dir, "src/pages/welcome/index_page.cr")).should be_false
        File.exists?(File.join(dir, "public/templates/shop/welcome/index_page.jinja")).should be_false
      end
    end
  end

  it "lists INERTIA_SECRET in .env.example and gives .env a random one" do
    with_project("inertia-react") do |dir|
      read(dir, ".env.example").should contain("\nINERTIA_SECRET=\n")
      read(dir, ".env").should match(/^INERTIA_SECRET=[0-9a-f]{64}$/m)
    end
  end

  it "builds the assets in the image and in CI" do
    with_project("inertia-vue", docker: true) do |dir|
      dockerfile = read(dir, "Dockerfile")
      dockerfile.lines.reject(&.starts_with?("#")).first.should eq "FROM node:22-slim AS assets"
      dockerfile.should contain("RUN npm run build")
      dockerfile.should contain("COPY --from=assets /app/public/build ./public/build")
      read(dir, ".github/workflows/ci.yml").should contain("npm install && npm run build")
    end
    with_project("tailwind", docker: true) do |dir|
      read(dir, "Dockerfile").should_not contain("node:")
      read(dir, ".github/workflows/ci.yml").should_not contain("npm")
    end
  end

  it "is for web projects: an api project keeps the default" do
    with_project("inertia-react", type: "api") do |dir, generator|
      generator.vite?.should be_false
      File.exists?(File.join(dir, "vite.config.js")).should be_false
    end
  end
end
