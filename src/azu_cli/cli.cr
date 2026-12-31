module AzuCLI
  # Main CLI class
  class CLI
    @commands : Hash(String, Commands::Base.class) = {} of String => Commands::Base.class
    @plugins : Array(Plugins::Base) = [] of Plugins::Base
    @middleware : Array(Middleware::Base) = [] of Middleware::Base

    # The names the CLI answers to (commands and their aliases).
    def command_names : Array(String)
      @commands.keys
    end

    # Every name and the command class it runs, in registration order.
    def registry : Hash(String, Commands::Base.class)
      @commands.dup
    end

    def initialize
      setup_commands
      setup_plugins
      setup_middleware
    end

    # Set up all CLI commands
    private def setup_commands
      # Project management commands
      register_command("new", Commands::New)
      register_command("init", Commands::Init)
      register_command("version", Commands::Version)
      register_command("help", Commands::Help)
      register_command("update", Commands::Update)

      # Code generation commands
      register_command("generate", Commands::Generate)
      register_command("g", Commands::Generate) # Alias
      register_command("undo", Commands::Undo)
      register_command("contracts:accept", Commands::ContractsAccept)

      # Database commands
      register_command("db:create", Commands::DB::Create)
      register_command("db:drop", Commands::DB::Drop)
      register_command("db:migrate", Commands::DB::Migrate)
      register_command("db:rollback", Commands::DB::Rollback)
      register_command("db:seed", Commands::DB::Seed)
      register_command("db:reset", Commands::DB::Reset)
      register_command("db:status", Commands::DB::Status)
      register_command("db:setup", Commands::DB::Setup)
      register_command("db:schema:load", Commands::DB::SchemaLoad)
      register_command("db:data:migrate", Commands::DB::DataMigrate)
      register_command("db:migrations:verify", Commands::DB::Verify)
      register_command("db:validate", Commands::DB::Validate)

      # Development server command
      register_command("serve", Commands::Serve)
      register_command("server", Commands::Serve) # Alias
      register_command("s", Commands::Serve)      # Short alias

      # Development workflow commands
      register_command("dev", Commands::Dev)
      register_command("connect", Commands::Connect)
      register_command("approve", Commands::Approve)
      register_command("routes", Commands::Routes)
      register_command("console", Commands::Console)
      register_command("config", Commands::Config)
      register_command("doctor", Commands::Doctor)
      register_command("mcp", Commands::MCP)

      register_command("joobq", Commands::JoobQ)

      # Job queue commands
      register_command("jobs:worker", Commands::Jobs::Worker)
      register_command("jobs:status", Commands::Jobs::Status)
      register_command("jobs:clear", Commands::Jobs::Clear)
      register_command("jobs:retry", Commands::Jobs::Retry)
      register_command("jobs:ui", Commands::Jobs::UI)
      register_command("jobs:pause", Commands::Jobs::Pause)
      register_command("jobs:resume", Commands::Jobs::Resume)
      register_command("jobs:dlq", Commands::Jobs::DLQ)

      # Durable runs (azu/runs)
      register_command("runs:list", Commands::RunsList)
      register_command("runs:show", Commands::RunsShow)
      register_command("runs:cancel", Commands::RunsCancel)
      register_command("runs:approve", Commands::RunsApprove)

      # The app's own tasks (src/tasks)
      register_command("task", Commands::Task)

      # Mail (azu/mail)
      register_command("mail:preview", Commands::MailPreview)

      # Uploaded files (azu/storage)
      register_command("storage:install", Commands::StorageInstall)
      register_command("storage:status", Commands::StorageStatus)
      register_command("storage:purge", Commands::StoragePurge)

      # Inbound mail (azu/mailbox)
      register_command("mailbox:install", Commands::MailboxInstall)
      register_command("mailbox:routes", Commands::MailboxRoutes)
      register_command("mailbox:list", Commands::MailboxList)
      register_command("mailbox:deliver", Commands::MailboxDeliver)
      register_command("mailbox:incinerate", Commands::MailboxIncinerate)

      # Desktop apps (azu/native)
      register_command("native:build", Commands::NativeBuildCommand)

      # Session commands
      register_command("session:setup", Commands::Session::Setup)
      register_command("session:clear", Commands::Session::Clear)

      # Testing command
      register_command("test", Commands::Test)
      register_command("t", Commands::Test) # Alias
      register_command("verify", Commands::Verify)

      # OpenAPI commands
      register_command("openapi:generate", Commands::OpenAPI::Generate)
      register_command("openapi:export", Commands::OpenAPI::Export)

      # Completion command
      register_command("completion", Commands::Completion)

      # Discovery, for scripts and agents
      register_command("commands", Commands::Catalog)
      register_command("context", Commands::Context)
      register_command("agents:init", Commands::AgentsInit)
    end

    # Register a command
    private def register_command(name : String, command_class : Commands::Base.class)
      @commands[name] = command_class
    end

    # Set up plugins
    private def setup_plugins
      # Load built-in plugins
      load_builtin_plugins
    end

    # Load built-in plugins
    private def load_builtin_plugins
      @plugins << Plugins::GeneratorPlugin.new

      # Call on_load for each plugin
      @plugins.each(&.on_load)
    end

    # Set up middleware
    private def setup_middleware
      @middleware << Middleware::Logging.new
      @middleware << Middleware::ErrorHandler.new
      @middleware << Middleware::Configuration.new
    end

    # Run the CLI with given arguments and return the process exit code (the entry point exits with it,
    # so the CLI can be driven from specs without ending the process)
    def run(args : Array(String)) : Int32
      if args.empty?
        show_help
        return 0
      end

      command_name = args[0]
      command_args = args[1..-1]

      if command_class = @commands[command_name]?
        code = execute_command(command_class, command_name, command_args)
        SelfUpdate::Notice.after(command_name, command_args)
        code
      else
        Logger.error("Unknown command: #{command_name}. Run 'azu help' (or 'azu commands') to see what exists.")
        Config::EXIT_INVALID_USAGE
      end
    end

    # Execute a command with middleware
    private def execute_command(command_class : Commands::Base.class, command_name : String, args : Array(String)) : Int32
      command = command_class.new
      target = command.stdout
      captured : IO::Memory? = nil

      begin
        command.parse_args(args)
        # With --json stdout carries exactly one document: what the command prints is collected first.
        if command.json?
          captured = IO::Memory.new
          command.stdout = captured
        end
        if early = command.preflight
          return finish(early, command, captured, target)
        end

        # Run middleware before command (a plugin may reject the arguments by raising)
        @middleware.each(&.before(command, args))
        @plugins.each(&.before_command(command, args))

        # Execute the command
        result = command.execute

        # Run middleware after command
        @middleware.each(&.after(command, result))
        @plugins.each(&.after_command(command, result))

        finish(result, command, captured, target)
      rescue ex : Exception
        # Run middleware on error
        @middleware.each(&.error(command, ex))
        @plugins.each(&.on_error(command, ex))

        finish(failure(ex, command), command, captured, target)
      end
    end

    # What an exception a command (or a plugin checking its arguments) raised means: one line, and exit code 2
    # when the arguments were the problem.
    private def failure(ex : Exception, command : Commands::Base) : Commands::Result
      case ex
      when ArgumentError
        Commands::Result.error("#{ex.message}. Run 'azu #{command.name} --help' for usage.", Config::EXIT_INVALID_USAGE)
      when File::NotFoundError     then Commands::Result.error("File not found: #{ex.message}")
      when File::AccessDeniedError then Commands::Result.error("Permission denied: #{ex.message}")
      else                              Commands::Result.error("Command failed: #{ex.message}")
      end
    end

    private def finish(result : Commands::Result, command : Commands::Base, captured : IO::Memory?, target : IO) : Int32
      code = handle_result(result, command)
      captured.try { |text| target.puts json_document(result, command, text.to_s, code) }
      code
    end

    # The one document of a `--json` run: the command's own when it printed one, else what happened.
    private def json_document(result : Commands::Result, command : Commands::Base, output : String, code : Int32) : String
      return output.chomp if command.native_json? && !output.blank?

      JSON.build do |json|
        json.object do
          json.field "ok", result.success?
          json.field "command", command.name
          json.field "exit_code", code
          json.field "message", result.message unless result.message.empty?
          json.field "output", output.chomp unless output.blank?
          unless result.success?
            json.field "error" do
              json.object do
                json.field "kind", code == Config::EXIT_INVALID_USAGE ? "usage" : "failure"
                json.field "message", result.error
              end
            end
          end
        end
      end
    end

    # Handle command result
    private def handle_result(result : Commands::Result, command : Commands::Base) : Int32
      if result.success?
        # A command that drew a card has shown its outcome; the summary line would repeat it
        Logger.info(result.message) unless result.message.empty? || command.drew_card?
        0
      else
        Logger.error(result.error) unless result.error.empty? || result.reported?
        result.exit_code
      end
    end

    # Show help
    private def show_help
      Commands::Help.new.execute
    end
  end
end
