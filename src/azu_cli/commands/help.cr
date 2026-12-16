require "./base"

module AzuCLI
  module Commands
    # Help command to display CLI help information
    class Help < Base
      def initialize
        super("help", "Show help information for Azu CLI")
      end

      def declares_options? : Bool
        true
      end

      # Help is text for a person; `azu commands --json` is the same information as data.
      def supports_json? : Bool
        false
      end

      def machine_output? : Bool
        true
      end

      protected def usage_arguments : String
        "[command]"
      end

      def examples : Array(String)
        ["azu help", "azu help generate", "azu commands --json"]
      end

      def execute : Result
        if early = preflight
          return early
        end
        command_name = positional.first?
        unless command_name
          show_general_help
          return success
        end
        return usage_error("Unknown command: #{command_name}. Run 'azu help' (or 'azu commands') to see what exists.") unless show_command_help(command_name)

        success
      end

      private def show_general_help
        stdout.puts "Azu CLI - Crystal web framework command line tool"
        stdout.puts "Version: #{AzuCLI::VERSION}"
        stdout.puts
        stdout.puts "Usage: azu <command> [options] [arguments]"
        stdout.puts
        stdout.puts "Project Commands:"
        stdout.puts "  new <project-name>     Create a new Azu project"
        stdout.puts "  init                   Initialize Azu in existing project"
        stdout.puts "  generate <type> <name> Generate code (alias: g); on a terminal it previews the files first"
        stdout.puts "  undo                   Revert the files of the last azu generate"
        stdout.puts
        stdout.puts "Database Commands:"
        stdout.puts "  db:create              Create the database"
        stdout.puts "  db:migrate             Run pending migrations"
        stdout.puts "  db:rollback            Rollback migrations"
        stdout.puts "  db:seed                Seed the database with data"
        stdout.puts "  db:reset               Reset database (drop, create, migrate)"
        stdout.puts "  db:status              Show migration status"
        stdout.puts "  db:setup               Setup database (create and migrate)"
        stdout.puts "  db:drop                Drop the database"
        stdout.puts "  db:schema:load         Load a schema file into the database"
        stdout.puts "  db:data:migrate        Run data migrations"
        stdout.puts "  db:migrations:verify   Verify that migrations roll back and re-apply"
        stdout.puts "  db:validate            Validate the database configuration and connection"
        stdout.puts
        stdout.puts "Development Commands:"
        stdout.puts "  joobq                  Manage queues, workflows and dead letters in a terminal dashboard"
        stdout.puts "  dev                    Run the app, rebuilding and restarting it when the code changes"
        stdout.puts "  connect                Monitor production over verified SSH (read-only local HUD)"
        stdout.puts "  serve                  Compile and run the app with a --production build (alias: s)"
        stdout.puts "  routes                 List the routes: method, path, endpoint, request/response, helpers"
        stdout.puts "  config                 Show the configuration of the application (secrets masked)"
        stdout.puts "  console                Open Crystal's interpreter with the app loaded (needs `crystal i`)"
        stdout.puts "  mcp                    Configure or run the native Azu Toolkit MCP server"
        stdout.puts "  doctor                 Check Crystal, shards, database, env, secrets and port"
        stdout.puts "  test                   Run application tests (alias: t)"
        stdout.puts
        stdout.puts "Job Queue Commands:"
        stdout.puts "  jobs:worker            Start background job workers"
        stdout.puts "  jobs:status            Show job queue status"
        stdout.puts "  jobs:clear             Clear job queues"
        stdout.puts "  jobs:retry             Retry failed jobs"
        stdout.puts "  jobs:ui                Start JoobQUI web interface"
        stdout.puts "  jobs:dlq               List dead-letter job IDs"
        stdout.puts "  jobs:pause             Pause queue claims"
        stdout.puts "  jobs:resume            Resume queue claims"
        stdout.puts
        stdout.puts "Session Commands:"
        stdout.puts "  session:setup          Setup session management"
        stdout.puts "  session:clear          Clear all sessions"
        stdout.puts
        stdout.puts "OpenAPI Commands:"
        stdout.puts "  openapi:export        Export an OpenAPI 3.1 spec from the code"
        stdout.puts "  openapi:generate      Generate code from an OpenAPI 3.1 spec"
        stdout.puts
        stdout.puts "Scripts and AI agents:"
        stdout.puts "  context                Describe the project (versions, models, routes, env names); --json for an agent"
        stdout.puts "  commands               List every command with its options; --json is the machine-readable catalog"
        stdout.puts "  agents:init            Write AGENTS.md and CLAUDE.md into a project (azu new writes them; --mcp adds .mcp.json)"
        stdout.puts "  Most commands take --json: exactly one JSON document on stdout, logs on stderr."
        stdout.puts "  Exit codes: 0 success, 1 failure, 2 invalid usage. Nothing prompts without a terminal."
        stdout.puts
        stdout.puts "Other Commands:"
        stdout.puts "  completion <shell>     Print a shell completion script (bash, zsh, fish)"
        stdout.puts "  version                Show version information"
        stdout.puts "  help [command]         Show this help or command help"
        stdout.puts
        stdout.puts "Generator Types:"
        stdout.puts "  model, endpoint, service, request, response, page, migration, data:migration, seed"
        stdout.puts "  scaffold, component, spark, spark:scaffold, middleware, validator, job, mailer, channel, auth, template, api_resource"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu new my-app"
        stdout.puts "  azu generate model User name:string email:string"
        stdout.puts "  azu generate auth"
        stdout.puts "  azu db:create"
        stdout.puts "  azu db:migrate"
        stdout.puts "  azu dev"
        stdout.puts "  azu routes --method POST"
        stdout.puts "  azu config --section database"
        stdout.puts "  azu doctor"
        stdout.puts "  azu test --watch"
        stdout.puts "  azu jobs:worker --workers 4"
        stdout.puts
        stdout.puts "For more information, visit: https://azutopia.gitbook.io/azu"
      end

      # Whether there was help to show for the name.
      private def show_command_help(command_name : String) : Bool
        # A command that declares its options writes its own help: the same text as `azu <command> --help`.
        if command = CLI.new.registry[command_name]?.try(&.new)
          if command.declares_options?
            stdout.puts(command.help_text)
            return true
          end
        end

        case command_name
        when "new"
          show_new_help
        when "generate", "g"
          show_generate_help
        when "db"
          show_db_help
        when "jobs"
          show_jobs_help
        when "session"
          show_session_help
        else
          return false
        end
        true
      end

      private def show_new_help
        stdout.puts "Usage: azu new <project-name> [options]"
        stdout.puts
        stdout.puts "Create a new Azu project with the specified name."
        stdout.puts
        stdout.puts "Options:"
        stdout.puts "  --type TYPE            Project type (web, api, cli) [default: web]"
        stdout.puts "  --api                  Shorthand for --type api"
        stdout.puts "  --db DATABASE          Database adapter (postgresql, mysql, sqlite) [default: postgresql]"
        stdout.puts "  --test TEST            Test framework (spec, minitest) [default: spec]"
        stdout.puts "  --ci CI                CI setup (\"GitHub Actions\" or \"None\") [default: GitHub Actions]"
        stdout.puts "  --no-ci                Skip the CI workflow"
        stdout.puts "  --docker               Generate a Dockerfile and .dockerignore (web and api)"
        stdout.puts "  --no-agents            Skip AGENTS.md and CLAUDE.md (the guide for AI coding agents)"
        stdout.puts "  --no-git               Skip git initialization"
        stdout.puts "  --no-example           Skip the example code"
        stdout.puts "  --no-joobq             Skip JoobQ integration"
        stdout.puts "  --name, --module, --author, --email, --license"
        stdout.puts "  --yes                  Non-interactive mode"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu new my-web-app"
        stdout.puts "  azu new my-api --type api --db sqlite --docker"
        stdout.puts "  azu new my-cli --type cli --yes"
      end

      private def show_generate_help
        stdout.puts "Usage: azu generate <type> <name> [options] [attributes]"
        stdout.puts
        stdout.puts "Generate code for your Azu project."
        stdout.puts
        stdout.puts "Generator Types:"
        stdout.puts "  model <name> [attr:type]       Model, with its migration"
        stdout.puts "  endpoint <name> [actions]      Endpoints with request and page"
        stdout.puts "  service <name> [methods]       Service"
        stdout.puts "  request <name> [attr:type]     Request contract"
        stdout.puts "  response <name> [attr:type]    Response object"
        stdout.puts "  page <name> [attr:type]        Page with its template"
        stdout.puts "  migration <name> [attr:type]   Database migration"
        stdout.puts "  data:migration <name>          Data migration"
        stdout.puts "  seed <name>                    Seed file"
        stdout.puts "  scaffold <name> [attr:type]    CRUD: model, endpoints, requests, pages, templates, migration"
        stdout.puts "  component <name> [attr:type]   Component"
        stdout.puts "  spark <name> [attr:type]       Live component (--page adds a demo route)"
        stdout.puts "  scaffold <name> --spark        Live database CRUD with shared updates"
        stdout.puts "  middleware <name>              Middleware (--type authentication, ...)"
        stdout.puts "  validator <name>               Custom validator (--record RECORD)"
        stdout.puts "  mailer <name>                  Mailer"
        stdout.puts "  channel <name>                 WebSocket channel"
        stdout.puts "  auth                           Session authentication (web projects)"
        stdout.puts "  job <name>, joobq              JoobQ jobs and setup"
        stdout.puts "  template, api_resource         Templates; API resource"
        stdout.puts
        stdout.puts "Options:"
        stdout.puts "  --force                    Overwrite existing files"
        stdout.puts "  --skip-tests               Do not generate the migration (generate model)"
        stdout.puts "  --skip COMPONENTS          Skip components (comma-separated)"
        stdout.puts "  --api-only, --web-only     Generate only API or only web components"
        stdout.puts "  --strategy STRATEGY        Authentication strategy (session)"
        stdout.puts "  --type TYPE, --record RECORD   Generator-specific options"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu generate model User name:string email:string age:int32"
        stdout.puts "  azu generate scaffold Post title:string content:text published:bool"
        stdout.puts "  azu generate channel Chat"
        stdout.puts "  azu generate auth"
      end

      private def show_db_help
        stdout.puts "Usage: azu db:<command> [options]"
        stdout.puts
        stdout.puts "Commands:"
        stdout.puts "  db:create, db:drop, db:setup, db:reset, db:migrate, db:rollback, db:status, db:seed,"
        stdout.puts "  db:schema:load, db:data:migrate, db:migrations:verify, db:validate"
        stdout.puts
        stdout.puts "Options (not every command takes every option):"
        stdout.puts "  --env, -e ENV            Environment [default: development]"
        stdout.puts "  --force, -f              Skip the confirmation (drop, reset, rollback)"
        stdout.puts "  --steps, -s N            Number of migrations (migrate, rollback)"
        stdout.puts "  --version, -v VERSION    Target migration version (migrate, rollback)"
        stdout.puts "  --dry-run                Show what would be done (migrate, rollback, data:migrate)"
        stdout.puts "  --seed / --no-seed       Seed after setup or reset"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu db:create"
        stdout.puts "  azu db:migrate"
        stdout.puts "  azu db:rollback --steps 2"
        stdout.puts "  azu db:reset --force"
      end

      private def show_jobs_help
        stdout.puts "Usage: azu jobs:<command> [options]"
        stdout.puts
        stdout.puts "Background job management with JoobQ."
        stdout.puts
        stdout.puts "Commands and options:"
        stdout.puts "  jobs:worker              --workers N, --queues LIST, --release, --api, --shutdown-timeout N"
        stdout.puts "  jobs:status              --queue NAME, --json"
        stdout.puts "  jobs:dlq                 --queue NAME, --limit N, --offset N, --json"
        stdout.puts "  jobs:pause               --queue NAME, --dry-run, --force"
        stdout.puts "  jobs:resume              --queue NAME, --dry-run, --force"
        stdout.puts "  Common: --boot FILE, --redis URL, --env NAME, --help"
        stdout.puts "  jobs:clear               --queue NAME, --all, --failed, --dry-run, --force"
        stdout.puts "  jobs:retry               --queue NAME, --all, --limit N, --dry-run, --force"
        stdout.puts "  jobs:ui                  --path DIR, --port PORT, --host HOST"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu jobs:worker --workers 4"
        stdout.puts "  azu jobs:clear --failed"
        stdout.puts "  azu jobs:retry --all --dry-run"
      end

      private def show_session_help
        stdout.puts "Usage: azu session:<command> [options]"
        stdout.puts
        stdout.puts "Commands:"
        stdout.puts "  session:setup            Setup session management"
        stdout.puts "  session:clear            Clear all sessions"
        stdout.puts
        stdout.puts "Options:"
        stdout.puts "  --backend, -b TYPE       Session backend (cookie, redis, memory)"
        stdout.puts "  --force, -f              Overwrite existing configuration (setup) / skip confirmation (clear)"
        stdout.puts
        stdout.puts "Examples:"
        stdout.puts "  azu session:setup --backend redis"
        stdout.puts "  azu session:clear"
        stdout.puts
        stdout.puts "Note: session:setup writes its own session initializer and handler, which conflict with the ones"
        stdout.puts "'azu generate auth' writes. Use one of them."
      end
    end
  end
end
