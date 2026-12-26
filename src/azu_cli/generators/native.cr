require "json"
require "teeplate"
require "./agents"
require "./app_wiring"

module AzuCLI
  module Generate
    # `azu generate native` and `azu new --native`: the app in a desktop window, on macOS and Linux.
    #
    #   src-tauri/                     the window's crate: azu's shell by path, its settings, the icons
    #   src/initializers/native.cr     the menu
    #   src/db/native_migrations.cr    the migrations, compiled in and run by an installed app before it opens
    #   the app file, src/server.cr, vite.config.js, package.json, shard.yml, .gitignore    wired
    class Native < TemplateFiles
      # The first azu with the native features the generated files use.
      AZU_VERSION = ">= 1.27.0, < 2.0"
      AZU_MINOR   = 27
      # The bundler. Check a new version with scripts/e2e_native_app.sh.
      TAURI_CLI = "2.13.1"
      DIRECTORY = "src-tauri"
      # All of them, also the ones the app does not read yet: sign-in added later finds its secret.
      SECRETS = %w[CSRF_SECRET SESSION_SECRET INERTIA_SECRET]
      # The page's address in the window, which is no website's.
      ORIGIN = "app://localhost"

      ENVIRONMENT = %(require "azu/env"\nAzu::Env.load_all\n)
      IGNORED     = <<-TEXT
        # the desktop window (azu generate native): what `azu dev --native` and `azu native:build` make
        /src-tauri/target/
        /src-tauri/gen/
        /src-tauri/bin/
        /src-tauri/app/

        TEXT

      class Tree < Teeplate::FileTree
        directory "#{__DIR__}/../templates/native"

        getter app_module : String
        getter binary_name : String
        getter title : String
        getter identifier : String
        getter schema_name : String

        def initialize(@app_module : String, @binary_name : String, @schema_name : String)
          @title = @binary_name.split('_', remove_empty: true).map(&.capitalize).join(' ')
          @identifier = "com.example.#{@binary_name.tr("_", "-")}"
        end
      end

      def initialize(app_module : String, @binary_name : String = Utils.binary_name)
        super(app_module)
      end

      def tree : Teeplate::FileTree
        Tree.new(app_module, @binary_name, database)
      end

      protected def wire(wiring : AppWiring) : Nil
        # The migrations are required as a folder, which git keeps only with a file in it.
        folder = AzuCLI::Config::Paths::MIGRATIONS
        wiring.file("#{folder}/.gitkeep", "") if Dir.glob(File.join(wiring.root, folder, "*.cr")).empty?
        boot(wiring)
        migrate_first(wiring)
        allow_window(wiring)
        bundler(wiring)
        requirement(wiring)
        wiring.edit(".gitignore", "Add to .gitignore:\n#{IGNORED}") do |source|
          source.includes?("/src-tauri/target/") ? source : "#{source.rstrip}\n#{IGNORED}"
        end
      end

      # Where the data folder's database and secrets reach the environment, before anything reads it.
      private def boot(wiring : AppWiring) : Nil
        call = %(Azu::Native.boot(secrets: #{SECRETS.inspect}))
        help = "In the app file, before `Azu::Env.load_all`, add:\nrequire \"azu/native/boot\"\n#{call}"
        wiring.edit(wiring.main_file, help) do |source|
          next source if source.includes?("Azu::Native.boot")
          next unless source.includes?(ENVIRONMENT)
          source.sub(ENVIRONMENT, <<-CRYSTAL)
            require "azu/env"
            require "azu/native/boot"
            # An installed desktop app keeps its database and its secrets in the person's data folder. Does nothing elsewhere.
            #{call}
            Azu::Env.load_all

            CRYSTAL
        end
      end

      private def migrate_first(wiring : AppWiring) : Nil
        run = "#{app_module}::NativeMigrations.run"
        help = "In the file that starts the server, add `require \"./db/native_migrations\"` and, before the start, `#{run}`"
        wiring.edit("src/server.cr", help) do |source|
          next source if source.includes?(run)
          app = source.match(/^require "\.\/[\w-]+"\n/m)
          start = /^#{Regex.escape(app_module)}\.start /m
          next unless app && source.matches?(start)
          source.sub(app[0], %(#{app[0]}require "./db/native_migrations"\n)).sub(start, "#{run}\n#{app_module}.start ")
        end
      end

      # Vite's dev server answers pages of this computer's websites. The window's page has another address.
      private def allow_window(wiring : AppWiring) : Nil
        return unless File.exists?(File.join(wiring.root, "vite.config.js"))
        help = "In vite.config.js allow the window's page to load from the dev server:\n" \
               "server: { cors: { origin: [defaultAllowedOrigins, \"#{ORIGIN}\"] } } // defaultAllowedOrigins is from \"vite\""
        wiring.edit("vite.config.js", help) do |source|
          next source if source.includes?(ORIGIN)
          import = %(import { defineConfig } from "vite"\n)
          setting = "cors: { origin: [defaultAllowedOrigins, \"#{ORIGIN}\"] }"
          generated = "  server: { "
          before = "  publicDir: false,\n" # of a project made before azu_cli wrote a `server:`
          anchor, edited =
            if source.includes?(generated)
              {generated, "  // The second address is the desktop window's (azu dev --native).\n#{generated}#{setting}, "}
            elsif !source.matches?(/^\s*server:/m)
              {before, "#{before}#{generated}#{setting} },\n"}
            else
              next
            end
          next unless source.includes?(import) && source.includes?(anchor)
          source.sub(import, %(import { defaultAllowedOrigins, defineConfig } from "vite"\n)).sub(anchor, edited)
        end
      end

      private def bundler(wiring : AppWiring) : Nil
        wiring.edit("package.json", "Add the bundler: npm install --save-dev --save-exact @tauri-apps/cli@#{TAURI_CLI}") do |source|
          next source if source.includes?(%("@tauri-apps/cli"))
          edited = source.sub(/^(\s*"devDependencies": \{\n)/m, %(\\1    "@tauri-apps/cli": "#{TAURI_CLI}",\n))
          next if edited == source
          begin
            JSON.parse(edited)
            edited
          rescue JSON::ParseException
            nil
          end
        end
      end

      private def requirement(wiring : AppWiring) : Nil
        wiring.edit("shard.yml", "In shard.yml require azu `#{AZU_VERSION}`") do |source|
          line = source.match(/^  azu:\n    github: azutoolkit\/azu\n    version: "?>= 1\.(\d+)\.\d+, < 2\.0"?$/m)
          next unless line
          next source if line[1].to_i >= AZU_MINOR
          source.sub(line[0], %(  azu:\n    github: azutoolkit/azu\n    version: "#{AZU_VERSION}"))
        end
      end
    end
  end
end
