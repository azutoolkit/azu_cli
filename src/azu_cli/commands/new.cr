require "./base"
require "option_parser"
require "../ui"
require "../agent_files"
require "./taken_module_names"

module AzuCLI
  module Commands
    # New command for creating new Azu projects
    class New < Base
      # Configuration properties
      property project_name : String = ""
      property module_name : String = ""
      property author : String = ""
      property email : String = ""
      property license : String = "MIT"
      property project_type : String = "web"
      # SQLite needs no server: `azu new blog && cd blog && azu db:setup && azu serve` works on a fresh machine
      property database : String = "sqlite"
      property test_framework : String = "spec"
      property ci_setup : String = "GitHub Actions"
      property docker_support : Bool = false
      # tailwind (the default, no node needed to run), vite, or inertia-react|vue|svelte
      property frontend : String = AzuCLI::Generate::Frontend::DEFAULT
      property git_init : Bool = true
      property include_example : Bool = true
      property include_joobq : Bool = true
      # AGENTS.md and CLAUDE.md, the guide for AI coding agents (`--no-agents` skips them)
      property agent_files : Bool = true
      property non_interactive : Bool = false
      # A desktop app (`azu generate native` in the new project)
      property native : Bool = false
      # rich, plain or json; nil decides from the terminal (`AZU_UI` is the same as an environment variable).
      property ui_mode : String? = nil
      @ui : UI::Reporter?
      @wizard_ran = false
      @frontend_given = false
      @joobq_given = false

      def initialize
        super("new", "Create a new Azu project")
      end

      protected def usage_arguments : String
        "<project-name> [options]"
      end

      protected def help_notes : String
        "On a terminal a wizard asks for what the options leave open; --yes (and --json) take the defaults instead.\n" \
        "Nothing is written when the name is refused or the directory exists."
      end

      def examples : Array(String)
        ["azu new blog", "azu new shop --frontend inertia-react --yes", "azu new shop_api --type api --db postgresql --yes", "azu new support --type agentic --yes", "azu new notes --native", "azu new tool --type cli --no-git --yes --json"]
      end

      def execute : Result
        if early = preflight
          return early
        end
        @ui_mode ||= value_option("ui").presence
        if (mode = @ui_mode) && !UI::Reporter::MODES.includes?(mode)
          return usage_error("--ui must be one of: #{UI::Reporter::MODES.join(", ")}")
        end
        # One JSON document cannot wait for answers.
        @non_interactive = true if json?
        if message = settle_native
          return usage_error(message)
        end

        # Set project name from argument if not set by flag
        if @project_name.empty?
          if name = positional.first?
            @project_name = name
          else
            return usage_error("Project name is required. Usage: azu new <project-name> [options]")
          end
        end

        # Validate project name
        unless valid_project_name?(@project_name)
          error_msg = "Invalid project name '#{@project_name}'.\n"
          error_msg += "  Project names must:\n"
          error_msg += "  • Start with a letter (not a number)\n"
          error_msg += "  • Contain only letters, numbers, underscores, and hyphens\n"
          error_msg += "  • Not be a Crystal reserved word (e.g., class, module, def)\n"
          error_msg += "  • Be convertible to a valid Crystal module name\n"
          error_msg += "\n  Example: my_app, blog, web_service"
          return usage_error(error_msg)
        end

        # Check if directory already exists
        if Dir.exists?(@project_name)
          return error("Directory '#{@project_name}' already exists. Choose a different name.")
        end

        # Show welcome message (the wizard has its own title bar; JSON output carries events only)
        Logger.announce("Creating new Azu project: #{@project_name}") if plain_output? && !wizard? && !json?

        # Gather configuration (interactive or from flags)
        unless gather_configuration
          return Result.error("Cancelled: nothing was written")
        end

        if message = delivery_error
          return usage_error(message)
        end

        # Show configuration summary
        show_configuration_summary

        ui.group("Compilation Progress") do
          generate_project
          post_generation_tasks
        end

        # Show success message
        show_success_message

        success("Project '#{@project_name}' created successfully")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--name NAME", "Project name") { |name| @project_name = name }
        parser.on("--module MODULE", "Module name (PascalCase)") { |mod| @module_name = mod }
        parser.on("--author AUTHOR", "Author name") { |author| @author = author }
        parser.on("--email EMAIL", "Author email") { |email| @email = email }
        parser.on("--license LICENSE", "License (MIT, Apache-2.0, GPL-3.0, etc.)") { |license| @license = license }
        parser.on("--type TYPE", "Project type (web, api, cli, agentic) [default: web]") { |type| @project_type = type }
        parser.on("--api", "Create API project (shorthand for --type api)") { @project_type = "api" }
        parser.on("--db DATABASE", "Database adapter (postgresql, mysql, sqlite) [default: sqlite]") { |db| @database = db }
        parser.on("--test TEST", "Test framework (spec, minitest) [default: spec]") { |test| @test_framework = test }
        parser.on("--ci CI", "CI setup (\"GitHub Actions\" or \"None\") [default: GitHub Actions]") { |value| @ci_setup = value }
        parser.on("--no-ci", "Skip the CI workflow") { @ci_setup = "None" }
        parser.on("--frontend FRONTEND", "Frontend (#{AzuCLI::Generate::Frontend::KINDS.join(", ")}; web projects) [default: tailwind]") do |frontend|
          @frontend = frontend
          @frontend_given = true
        end
        parser.on("--native", "Desktop app for macOS and Linux: SQLite, no JoobQ, inertia-react unless --frontend says else; asks nothing") { @native = true }
        parser.on("--docker", "Generate a Dockerfile and .dockerignore (web and api projects)") { @docker_support = true }
        parser.on("--no-docker", "Skip Docker support") { @docker_support = false }
        parser.on("--git", "Initialize Git repository [default]") { @git_init = true }
        parser.on("--no-git", "Skip Git initialization") { @git_init = false }
        parser.on("--example", "Include example code [default]") { @include_example = true }
        parser.on("--no-example", "Skip example code") { @include_example = false }
        parser.on("--joobq", "Include JoobQ for background jobs [default]") { @include_joobq = @joobq_given = true }
        parser.on("--no-joobq", "Skip JoobQ integration") { @include_joobq = false }
        parser.on("--no-agents", "Skip AGENTS.md and CLAUDE.md (the guide for AI coding agents)") { @agent_files = false }
        parser.on("--yes", "Non-interactive mode (use defaults)") { @non_interactive = true }
      end

      # False when the wizard was cancelled.
      private def gather_configuration : Bool
        if @non_interactive
          # Use defaults or provided flags
          set_defaults
        elsif wizard?
          return false unless run_wizard
        else
          # Interactive prompts
          interactive_configuration
        end

        # Set module name if not provided
        if @module_name.empty?
          @module_name = self.class.module_name_for(@project_name)
        end
        true
      end

      def self.module_name_for(project_name : String) : String
        project_name.split(/[-_]/).map(&.capitalize).join
      end

      def self.git_config(key : String) : String?
        new.get_git_config(key)
      end

      # The progress reporter: a live card on a terminal, lines on a pipe, NDJSON with --ui json.
      def ui : UI::Reporter
        @ui ||= UI::Reporter.build(@ui_mode, stdout)
      end

      def ui=(reporter : UI::Reporter)
        @ui = reporter
      end

      private def plain_output? : Bool
        ui.is_a?(UI::Plain)
      end

      # The wizard runs when the prompts would: rich output and a keyboard on the other end.
      private def wizard? : Bool
        !@non_interactive && ui.rich? && STDIN.tty? && ui.as(UI::Rich).terminal.interactive?
      end

      private def set_defaults
        @author = get_git_config("user.name") || "Your Name" if @author.empty?
        @email = get_git_config("user.email") || "your.email@example.com" if @email.empty?
      end

      private def get_example_description : String
        case @project_type
        when "web"
          "endpoint"
        when "api"
          "API endpoint"
        when "agentic"
          "refunds: an agent asks, a person approves"
        when "cli"
          "command"
        else
          "code"
        end
      end

      def get_git_config(key : String) : String?
        # Validate key to prevent shell injection - only allow safe git config keys
        unless key.matches?(/^[a-z][a-z0-9.\-]*$/i)
          Logger.debug("Invalid git config key format: #{key}")
          return
        end

        # Use Process.run for safer execution
        process = Process.new("git", ["config", "--global", key], output: Process::Redirect::Pipe, error: Process::Redirect::Close)
        output = process.output.gets_to_end.strip
        process.wait
        output.empty? ? nil : output
      rescue ex : Exception
        Logger.debug("Failed to get git config #{key}: #{ex.message}")
        nil
      end

      # Crystal reserved words that cannot be used as project names
      CRYSTAL_RESERVED_WORDS = %w[
        abstract alias annotation as asm begin break case class def do else elsif end ensure enum
        extend false for fun if include instance_sizeof is_a? lib macro module next nil of out
        pointerof private protected require rescue responds_to? return select self sizeof struct
        super then true type typeof union uninitialized unless until verbatim when while with yield
      ]

      private def valid_project_name?(name : String) : Bool
        return false if name.empty?

        # Project name must start with a letter
        return false unless name[0].ascii_letter?

        # Must not start or end with hyphen or underscore
        return false if name.starts_with?("-") || name.ends_with?("-")
        return false if name.starts_with?("_") || name.ends_with?("_")

        # Must contain only valid characters
        return false unless name.matches?(/^[a-zA-Z][a-zA-Z0-9_-]*$/)

        # Cannot be a Crystal reserved word
        return false if CRYSTAL_RESERVED_WORDS.includes?(name.downcase)

        # Module name (derived from project name) must also be valid
        module_name = name.split(/[-_]/).map(&.capitalize).join
        return false unless module_name.matches?(/^[A-Z][a-zA-Z0-9]*$/)
        return false if CRYSTAL_RESERVED_WORDS.includes?(module_name.downcase)

        true
      end

      # agentic is a web project with sign-in, agents and durable runs in it: a start, not a kind of its own. Every other
      # command takes the finished project for the web project it is.
      PROJECT_TYPES = ["web", "api", "cli", "agentic"]
      # The adapters Generate::Project knows, with the aliases it accepts
      DATABASES = ["sqlite", "sqlite3", "postgresql", "postgres", "pg", "mysql"]

      private def delivery_error : String?
        if TAKEN_MODULE_NAMES.includes?(@module_name)
          return "The module name '#{@module_name}' is taken by Crystal or Azu, so the project would not compile. " \
                 "Choose another with --module (for example --module #{@module_name}App)."
        end
        unless PROJECT_TYPES.includes?(@project_type)
          return "Unknown project type '#{@project_type}'. Choose one of: #{PROJECT_TYPES.join(", ")}."
        end
        unless @project_type == "cli" || DATABASES.includes?(@database)
          return "Unknown database adapter '#{@database}'. Choose one of: sqlite, postgresql, mysql."
        end
        unless AzuCLI::Generate::Project::CI_SETUPS.includes?(@ci_setup)
          return "Unknown CI setup '#{@ci_setup}'. Choose one of: #{AzuCLI::Generate::Project::CI_SETUPS.join(", ")}."
        end
        unless AzuCLI::Generate::Frontend::KINDS.includes?(@frontend)
          return "Unknown frontend '#{@frontend}'. Choose one of: #{AzuCLI::Generate::Frontend::KINDS.join(", ")}."
        end
        return agentic_error if @project_type == "agentic"
        if @frontend != AzuCLI::Generate::Frontend::DEFAULT && @project_type != "web"
          return "--frontend #{@frontend} is for web projects; a #{@project_type} project renders no pages."
        end
        "--docker is for web and api projects; a cli project has no server to run in a container." if @docker_support && @project_type == "cli"
      end

      # What a desktop app needs leaves nothing for the wizard to ask. Returns why the options given cannot be one.
      private def settle_native : String?
        return unless @native
        unless @project_type == "web"
          return "--native is for web projects: a desktop window shows the app's pages, which --type #{@project_type} #{@project_type == "agentic" ? "keeps behind a worker and Redis" : "does not have"}."
        end
        return "An installed desktop app keeps its data in a SQLite file: leave out --db #{@database}." unless @database.starts_with?("sqlite")
        return "An installed desktop app has no Redis for JoobQ: leave out --joobq." if @joobq_given

        @non_interactive = true
        @include_joobq = false
        @frontend = "inertia-react" unless @frontend_given
        nil
      end

      private def agentic_error : String?
        return "An agentic project keeps its runs in JoobQ: leave out --no-joobq." unless @include_joobq
        if @frontend.starts_with?("inertia")
          return "The pages of an agentic project are Jinja templates: use --frontend tailwind or vite."
        end
        taken = @include_example ? %w[Agent User Refund] : %w[Agent User]
        if taken.includes?(@module_name)
          return "An agentic project has a model #{@module_name}, so its module needs another name: choose one with --module."
        end
        "The specs of an agentic project are written for Crystal's spec: leave out --test #{@test_framework}." unless @test_framework == "spec"
      end

      def agentic? : Bool
        @project_type == "agentic"
      end

      # The type the generators know: agentic adds to a web project.
      def base_type : String
        agentic? ? "web" : @project_type
      end

      def main_file : String
        case base_type
        when "web"
          "server.cr"
        when "api"
          "api.cr"
        when "cli"
          "#{@project_name}.cr"
        else
          "server.cr"
        end
      end

      # What to run after `azu new`, in order. `azu db:setup` creates the database and runs the migrations, so it
      # works on a fresh project; the app listens on azu's default port, the PORT of the generated .env.
      def next_steps : Array(String)
        return ["cd #{@project_name}", "shards build", "./bin/#{@project_name.downcase.gsub(/[^a-z0-9_]/, "_")} --help"] if @project_type == "cli"

        url = "http://localhost:#{AzuCLI::Config::Ports::DEV_SERVER}"
        steps = ["cd #{@project_name}", "azu db:setup"]
        return steps + ["npm install", "azu dev --native", "Make an installer: azu native:build"] if @native
        steps.unshift("Start Redis: redis-server") if agentic?
        # A Vite frontend has no committed build: `azu dev` runs Vite beside the app once the packages are installed.
        steps += @frontend == AzuCLI::Generate::Frontend::DEFAULT ? ["azu serve"] : ["npm install", "azu dev"]
        steps << (@project_type == "api" ? "Test: curl #{url}/health" : "Visit: #{url}")
        steps << "#{agentic? ? "In another terminal" : "Start background workers"}: azu jobs:worker" if @include_joobq
        steps << "Sign up, then add an agent: #{url}/account/agents" if agentic?
        steps
      end

      # A database with a server has to be running before `azu db:setup`; SQLite is a file the command creates
      def database_hint : String?
        return if @project_type == "cli" || @database.starts_with?("sqlite")
        "azu db:setup needs a running #{@database} server: DATABASE_URL is in .env.development"
      end

      private def show_success_message
        lines = [] of Array(UI::Seg)
        next_steps.each do |step|
          if step.includes?(": ")
            label, value = step.split(": ", 2)
            lines << [UI::Seg["  #{label}: ", UI::Token::Muted], UI::Seg[value, UI::Token::Blue]]
          else
            lines << [UI::Seg["  $ ", UI::Token::Muted], UI::Seg[step]]
          end
        end
        database_hint.try { |hint| lines << [UI::Seg["  ▲ #{hint}", UI::Token::Amber]] }

        if @include_joobq && (base_type == "web" || base_type == "api")
          lines << [] of UI::Seg
          lines << [UI::Seg["JoobQ  ", UI::Token::Purple], UI::Seg["config/jobs.yml · src/initializers/joobq.cr · src/worker.cr", UI::Token::Muted]]
          lines << [UI::Seg["       azu generate job <name> [params]", UI::Token::Muted]]
        end
        unless @project_type == "cli"
          lines << [] of UI::Seg
          lines << [UI::Seg["▸ ", UI::Token::Purple], UI::Seg["Try  ", UI::Token::Muted], UI::Seg["azu g scaffold post title:string body:text", UI::Token::Text],
                    UI::Seg["  then watch azu dev rebuild", UI::Token::Muted]]
        end
        lines << [UI::Seg["Docs https://azutoolkit.org · Support https://github.com/azutoolkit/azu", UI::Token::Muted]]
        ui.panel("#{@project_name} is ready", lines, badge: "✔", tone: UI::Token::Green)
      end
    end
  end
end

require "./new/*"
