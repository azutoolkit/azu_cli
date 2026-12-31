require "teeplate"
require "./joobq"
require "./frontend"

module AzuCLI
  module Generate
    # Project generator that creates a new Azu project from templates
    class Project < Teeplate::FileTree
      directory "#{__DIR__}/../templates/project"
      OUTPUT_DIR = "./"

      # The Crystal release the generated project is built and tested with (`.tool-versions`, the
      # Dockerfile and the CI workflow): the newest patch release, for its security fixes.
      CRYSTAL_VERSION = "1.22.3"

      # The oldest Crystal the generated project (and the CLI) builds with: the `crystal:` line of both shard.yml files.
      CRYSTAL_FLOOR = "1.22.1"

      # The C compiler driver Crystal links with, in the generated CI job and Dockerfile. The
      # crystallang/crystal image is Ubuntu 26.04 with binutils 2.46, whose `ld` reads the `@` in Crystal's
      # symbol names as symbol versions and writes one version definition per exported symbol (Crystal links
      # with -rdynamic): past 32767 of them the version index overflows and the binary dies at start with
      # `symbol lookup error: undefined symbol: environ, version ...`. lld does not (gold is gone from 2.46).
      LINKER_CC = "cc -fuse-ld=lld"
      CI_SETUPS = ["GitHub Actions", "None"]

      # The port the generated app listens on (its .env, Dockerfile, README and config files)
      def port : Int32
        AzuCLI::Config::Ports::DEV_SERVER
      end

      # Project configuration properties
      property project : String
      property module_name : String
      property author : String
      property email : String
      property license : String
      property project_type : String
      property database : String
      property test_framework : String
      property ci_setup : String
      property docker_support : Bool
      property git_init : Bool
      property include_example : Bool
      property include_joobq : Bool
      property github_name : String
      property env : String
      # Folder of the app's own templates under public/templates: where `Azu::Templates::Renderable#page_path`
      # looks for `<Module>::Welcome::IndexPage`, so the module name underscored, not the project name
      getter app_dir : String
      # What node builds: the default Tailwind CLI setup, or a Vite frontend (`Frontend::KINDS`)
      getter frontend : Frontend
      @csrf_secret : String?
      @inertia_secret : String?

      # The azu requirement of every generated project. 1.6.0 is the first release with `azu/mail` and
      # `azu/features` (the mailer and feature generators refuse an azu without them) and with `azu/vite` and
      # `azu/inertia` (the `--frontend` projects). 1.6.1 is the first whose Spark renders a state assigned records
      # that equal the old ones by key (CQL 1.2's record equality): the Spark scaffold's reloaded list relies on it.
      # 1.25.0 is the first with everything `generate policy`, `ai`, `run` and `mcp_tool` build on, and it enforces
      # access rules on mounted routes and in worker processes. 1.38.0 is the first with app tasks
      # (`azu/app_tasks`), which every project's `src/tasks` and `generate task` use. 1.39.1 is the first that
      # reports inbound mail to `azu dev`; it is routed since 1.39.0, which `mailbox:install` and `generate mailbox` need.
      AZU_VERSION = ">= 1.39.1, < 2.0"
      # 1.2.1 is the first with what the generated migrations and the CLI's database scripts use: `change`,
      # `CQL::Database.create`/`.drop` and `MigratorConfig#schema_header`. 1.2.8 is the first that migrates and rolls
      # back a MySQL database with a migration applied already, and that keeps a TEXT column in schema.cr there.
      CQL_VERSION = ">= 1.2.8, < 2.0"

      def initialize(@project : String, @module_name : String, @author : String, @email : String,
                     @license : String = "MIT", @project_type : String = "web",
                     @database : String = "sqlite", @test_framework : String = "spec",
                     @ci_setup : String = "GitHub Actions", @docker_support : Bool = false,
                     @git_init : Bool = true, @include_example : Bool = true, @include_joobq : Bool = true,
                     @env : String = "development", frontend : String = Frontend::DEFAULT)
        @app_dir = @module_name.underscore
        @frontend = Frontend.new(web_project? ? frontend : Frontend::DEFAULT, @module_name)
        # Extract GitHub username from email or use author name
        @github_name = extract_github_name(@email, @author)
      end

      # What a person typed (their name, their email) as one YAML value: plain when it can only be read as text, else
      # quoted (a JSON string is a YAML string).
      def yaml_text(text : String) : String
        plain = text.matches?(/\A\p{L}[\p{L}\p{N} _.+\-'@<>()]*\z/) && text == text.strip && !text.matches?(/\A(?:true|false|yes|no|on|off|null|y|n)\z/i)
        plain ? text : text.to_json
      end

      # Secret the CSRF handler signs its tokens with; goes into the git-ignored .env as CSRF_SECRET (the app loads it at boot with Azu::Env.load_all)
      def csrf_secret : String
        @csrf_secret ||= Random::Secure.hex(32)
      end

      # Signs the cookie Inertia keeps validation errors in; INERTIA_SECRET in the git-ignored .env
      def inertia_secret : String
        @inertia_secret ||= Random::Secure.hex(32)
      end

      def vite? : Bool
        @frontend.vite?
      end

      def inertia? : Bool
        @frontend.inertia?
      end

      def azu_version : String
        AZU_VERSION
      end

      def cql_version : String
        CQL_VERSION
      end

      # Writes the node side of a Vite frontend into the rendered project; nothing for the default.
      def render_frontend(directory : String) : Array(String)
        @frontend.render(directory)
      end

      # Files of the default frontend a Vite project replaces (package.json, written by `Frontend`) or
      # no longer has (the CSS the Tailwind CLI built, the Jinja welcome page of an Inertia project).
      private def replaced_by_frontend?(path : String) : Bool
        return false unless vite?
        return true if {"package.json", "package-lock.json", "public/assets/app.css"}.includes?(path)
        inertia? && {"src/pages/welcome/index_page.cr", "public/templates/#{@app_dir}/welcome/index_page.jinja"}.includes?(path)
      end

      # Extract GitHub username from email or fallback to author name
      private def extract_github_name(email : String, author : String) : String
        if email.includes?("@")
          username = email.split("@")[0]
          # Clean up common email prefixes/suffixes
          username = username.gsub(/[^a-zA-Z0-9_-]/, "").downcase
          username.empty? ? author.downcase.gsub(/\s+/, "") : username
        else
          author.downcase.gsub(/\s+/, "")
        end
      end

      # Get database adapter name for dependencies
      def database_adapter : String
        case @database
        when "postgresql", "postgres", "pg"
          "pg"
        when "mysql"
          "mysql"
        when "sqlite", "sqlite3"
          "sqlite3"
        else
          "pg" # Default to PostgreSQL
        end
      end

      # Get CQL adapter class name based on database choice
      def cql_adapter_class : String
        case @database
        when "postgresql", "postgres", "pg"
          "CQL::Adapter::Postgres"
        when "mysql"
          "CQL::Adapter::MySql"
        when "sqlite", "sqlite3"
          "CQL::Adapter::SQLite"
        else
          "CQL::Adapter::Postgres"
        end
      end

      def database_env_url : String
        case @database
        when "postgresql", "postgres", "pg"
          %(postgresql://localhost/#{@project}_\#{ENV["CRYSTAL_ENV"]? || "development"})
        when "mysql"
          %(mysql://root@localhost/#{@project}_\#{ENV["CRYSTAL_ENV"]? || "development"}?ssl-mode=required)
        when "sqlite", "sqlite3"
          %(sqlite3://./db/#{@project}_\#{ENV["CRYSTAL_ENV"]? || "development"}.db)
        else
          %(postgresql://localhost/#{@project}_\#{ENV["CRYSTAL_ENV"]? || "development"})
        end
      end

      # Get database dependency for shard.yml
      def database_dependency : String
        case database_adapter
        when "pg"
          <<-DEPS
            pg:
              github: will/crystal-pg
            DEPS
        when "mysql"
          <<-DEPS
            mysql:
              github: crystal-lang/crystal-mysql
            DEPS
        when "sqlite3"
          <<-DEPS
            sqlite3:
              github: crystal-lang/crystal-sqlite3
            DEPS
        else
          <<-DEPS
            pg:
              github: will/crystal-pg
            DEPS
        end
      end

      # Get test framework dependency
      def test_dependency : String
        case @test_framework
        when "spec"
          "" # Built into Crystal
        when "minitest"
          <<-DEPS
            minitest:
              github: ysbaddaden/minitest.cr
            DEPS
        else
          ""
        end
      end

      def crystal_version : String
        CRYSTAL_VERSION
      end

      def linker_cc : String
        LINKER_CC
      end

      # Check if project should include CI configuration
      def has_ci? : Bool
        @ci_setup == "GitHub Actions"
      end

      # Packages the build needs: what the e2e CI job installs, plus the SQLite headers on SQLite. lld is the
      # linker (`LINKER_CC`).
      def build_packages : String
        packages = %w[libreadline-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev lld]
        packages << "libsqlite3-dev" if database_adapter == "sqlite3" && !cli_project?
        packages.join(" ")
      end

      # The shared libraries the release binary links against, and curl for the health check.
      def runtime_packages : String
        packages = %w[ca-certificates curl tzdata libssl3t64 libyaml-0-2 libevent-2.1-7t64 libpcre2-8-0 libgc1 libxml2-16 libgmp10 zlib1g]
        packages << "libsqlite3-0" if database_adapter == "sqlite3"
        packages.join(" ")
      end

      def test_command : String
        @test_framework == "minitest" ? "crystal run spec/test_helper.cr" : "crystal spec"
      end

      # Check if it's a web project type
      def web_project? : Bool
        @project_type == "web"
      end

      # Check if it's an API project type
      def api_project? : Bool
        @project_type == "api"
      end

      # Check if it's a CLI project type
      def cli_project? : Bool
        @project_type == "cli"
      end

      # Get the main file extension based on project type
      def main_file : String
        case @project_type
        when "web"
          "server.cr"
        when "api"
          "api.cr"
        when "cli"
          "#{@project}.cr"
        else
          "server.cr"
        end
      end

      # Get the binary name for targets
      def binary_name : String
        @project.downcase.gsub(/[^a-z0-9_]/, "_")
      end

      # Get example endpoint or component based on project type
      def example_component : String
        case @project_type
        when "web"
          "welcome endpoint with HTML page"
        when "api"
          "health check API endpoint"
        when "cli"
          "version and help commands"
        else
          "welcome endpoint"
        end
      end

      # Check if JoobQ should be included
      def has_joobq? : Bool
        @include_joobq && (@project_type == "web" || @project_type == "api")
      end

      # Generate schema class name from project name
      # Examples: "blog" → "BlogDB", "my_blog" → "MyBlogDB"
      def schema_name : String
        @module_name + "DB"
      end

      # Generate schema symbol from project name
      # Examples: "blog" → "blog_db", "my_blog" → "my_blog_db"
      def schema_symbol : String
        "#{@project.downcase.tr("-", "_")}_db"
      end

      # Teeplate renders these (it never calls a `filter`): a cli project gets only CLI_FILES, the
      # delivery files only when asked for.
      def rendered_file_entries
        file_entries.select do |entry|
          path = entry.path.to_s
          next false if cli_project? && !cli_files.includes?(path)
          next false if replaced_by_frontend?(path)
          next false if path == "src/pages/welcome/index_props.cr" && !inertia?
          !((!@docker_support && (path.ends_with?("Dockerfile") || path.ends_with?(".dockerignore"))) ||
            (!has_ci? && path.includes?(".github/")))
        end
      end

      # A cli project: the program, its specs and the project files; no server, database, jobs or assets.
      CLI_FILES = %w[.editorconfig .gitignore .tool-versions LICENSE README.md shard.yml spec/spec_helper.cr .github/workflows/ci.yml]

      private def cli_files : Array(String)
        CLI_FILES + ["src/#{@project}.cr", "spec/#{@project}_spec.cr"]
      end
    end
  end
end
