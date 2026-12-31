require "./base"

module AzuCLI
  module Commands
    # Help command to display CLI help information
    class Help < Base
      def initialize
        super("help", "Show help information for Azu CLI")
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
        stdout.puts "  contracts:accept       Pin what the app promises in azu.contracts.lock (a person's step)"
        stdout.puts "  native:build           Build the installer of a desktop app (.deb, .app and .dmg)"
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
        stdout.puts "Durable Run Commands (azu/runs):"
        stdout.puts "  runs:list              List the app's durable runs"
        stdout.puts "  runs:show              Show one run's steps and the approval it waits on"
        stdout.puts "  runs:cancel            Cancel a run"
        stdout.puts "  runs:approve           Approve or decline a waiting step (a person, at a terminal)"
        stdout.puts
        stdout.puts "Mail Commands (azu/mail):"
        stdout.puts "  mail:preview           List the app's mail previews, or build one"
        stdout.puts
        stdout.puts "Storage Commands (azu/storage):"
        stdout.puts "  storage:install        Add uploaded files to the project: tables, initializer, settings"
        stdout.puts "  storage:status         Show where files are kept, how many, and how many no record has"
        stdout.puts "  storage:purge          Delete files that no record has"
        stdout.puts
        stdout.puts "Mailbox Commands (azu/mailbox):"
        stdout.puts "  mailbox:install        Add inbound mail to the project: tables, initializer, routes, settings"
        stdout.puts "  mailbox:routes         List which mailbox takes which mail, in order"
        stdout.puts "  mailbox:list           Count the mails the app received and list the newest"
        stdout.puts "  mailbox:deliver        Give the app a mail from a file and have its mailbox process it now"
        stdout.puts "  mailbox:incinerate     Delete received mails that are finished and old"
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
        stdout.puts "  task                   List the app's tasks (src/tasks), or run one"
        stdout.puts "  context                Describe the project (versions, models, routes, env names); --json for an agent"
        stdout.puts "  commands               List every command with its options; --json is the machine-readable catalog"
        stdout.puts "  agents:init            Write AGENTS.md and CLAUDE.md into a project (azu new writes them; --mcp adds .mcp.json)"
        stdout.puts "  Most commands take --json: exactly one JSON document on stdout, logs on stderr."
        stdout.puts "  Exit codes: 0 success, 1 failure, 2 invalid usage. Nothing prompts without a terminal."
        stdout.puts
        stdout.puts "Other Commands:"
        stdout.puts "  completion <shell>     Print a shell completion script (bash, zsh, fish)"
        stdout.puts "  version                Show version information"
        stdout.puts "  update                 Update the CLI to its latest release"
        stdout.puts "  help [command]         Show this help or command help"
        stdout.puts
        stdout.puts "Generator Types:"
        stdout.puts "  model, endpoint, service, request, response, page, migration, data:migration, seed"
        stdout.puts "  scaffold, component, spark, spark:scaffold, middleware, validator, job, mailer, feature, policy, ai, run, mcp_tool, agents, native, channel, auth, template, api_resource, client"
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
        stdout.puts "For more information, visit: https://azutoolkit.org/docs/cli/"
      end

      # Whether there was help to show for the name.
      private def show_command_help(command_name : String) : Bool
        # A command that declares its options writes its own help: the same text as `azu <command> --help`.
        if command = CLI.new.registry[command_name]?.try(&.new)
          stdout.puts(command.help_text)
          return true
        end

        case command_name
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
