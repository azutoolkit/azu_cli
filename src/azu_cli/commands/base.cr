require "option_parser"
require "json"
require "../ui"

module AzuCLI
  module Commands
    # Result class for command execution
    class Result
      property success : Bool
      property message : String
      property error : String
      # The process exit code the CLI ends with: 0 for success, 1 for a failure, 2 for invalid usage.
      property exit_code : Int32
      # Whether the command has printed the error already (the CLI then does not print it again).
      property? reported : Bool = false

      def initialize(@success : Bool, @message : String = "", @error : String = "", exit_code : Int32? = nil)
        @exit_code = exit_code || (success ? 0 : 1)
      end

      def self.success(message : String = "") : Result
        new(true, message)
      end

      def self.error(error : String, exit_code : Int32 = 1) : Result
        new(false, "", error, exit_code)
      end

      def success? : Bool
        @success
      end
    end

    # One option of a command, as `--help` and `azu commands --json` list it.
    record Option, names : Array(String), value : String?, description : String do
      include JSON::Serializable

      # `-e NAME` and `--env NAME` are one option named by both, taking NAME.
      def self.from(flags : Array(String), description : String) : Option
        value = flags.compact_map { |flag| flag.split(/[ =]/, 2)[1]? }.first?
        new(flags.map(&.split(/[ =]/, 2).first), value, description)
      end
    end

    # An OptionParser that remembers what was declared on it.
    class DeclaredOptions < OptionParser
      getter declared = [] of Option

      def on(flag : String, description : String, &block : String ->)
        @declared << Option.from([flag], description)
        super(flag, description, &block)
      end

      def on(short_flag : String, long_flag : String, description : String, &block : String ->)
        @declared << Option.from([short_flag, long_flag], description)
        super(short_flag, long_flag, description, &block)
      end
    end

    # Base command class for all Azu CLI commands
    abstract class Base
      property name : String
      property description : String
      property args : Array(String)
      property all_args : Array(String)
      # Where a command writes its data (a table, JSON, help); replaced in specs.
      property stdout : IO = STDOUT

      def initialize(@name : String, @description : String = "")
        @args = [] of String
        @all_args = [] of String
      end

      # Abstract method that all commands must implement
      abstract def execute : Result

      @ui : UI::Reporter?

      # How the command shows progress and results: cards on a terminal, lines on a pipe, NDJSON with `--ui json`
      # (`--ui` or AZU_UI pick one). Specs set it, or get plain lines because their stdout is not a terminal.
      def ui : UI::Reporter
        @ui ||= UI::Reporter.build(value_option("ui").presence, stdout)
      end

      def ui=(reporter : UI::Reporter)
        @ui = reporter
      end

      # Whether the command has drawn a card (its outcome is on the screen).
      def drew_card? : Bool
        @ui.as?(UI::Rich).try(&.drawn?) || false
      end

      # Whether the command draws cards (a color terminal, not CI, not --ui plain/json).
      def rich? : Bool
        ui.rich?
      end

      # Whether stdout carries the command's data (a table, JSON): then the CLI adds no log lines of its own to it.
      def machine_output? : Bool
        false
      end

      # Options every command accepts; a command adds its own in `options`.
      @parser : OptionParser?
      @usage_problem : String?
      @help_requested = false
      # The arguments that are not options, in order.
      getter positional : Array(String) = [] of String

      # The command's own options. A command refuses an option it does not declare (exit code 2) and answers
      # `--help` without running: see `preflight`.
      protected def options(parser : OptionParser) : Nil
      end

      # The line after "Usage: azu <name>" in the generated help.
      protected def usage_arguments : String
        "[options]"
      end

      # The command line as the help and the reference show it.
      def usage : String
        "azu #{name} #{usage_arguments}".strip
      end

      # Whether `-h` means help (a command may use the letter for an option of its own).
      protected def short_help? : Bool
        true
      end

      # Whether `--json` asked for one JSON document on stdout instead of text.
      getter? json = false

      # Whether the command can answer with one JSON document. A command that streams (a server, a watcher,
      # an interactive session) cannot, and does not accept `--json`.
      def supports_json? : Bool
        true
      end

      # Whether `--json` is among the command's options.
      def json_option? : Bool
        supports_json?
      end

      # Whether the command prints a JSON document of its own with `--json` (the CLI then adds no envelope).
      def native_json? : Bool
        false
      end

      # What follows the options in the help: what the command does in detail, its exit codes.
      protected def help_notes : String
        ""
      end

      # Command lines shown at the end of the help and in `azu commands --json`.
      def examples : Array(String)
        [] of String
      end

      private def build_parser : DeclaredOptions
        parser = DeclaredOptions.new
        parser.banner = "Usage: #{usage}\n\n#{description}\n\nOptions:"
        options(parser)
        parser.on("--json", "Print one JSON document on stdout instead of text") { @json = true } if supports_json?
        parser.on("--ui MODE", "Output: rich, plain or json (default: rich on a terminal)") { }
        if short_help?
          parser.on("-h", "--help", "Show this help") { @help_requested = true }
        else
          parser.on("--help", "Show this help") { @help_requested = true }
        end
        parser.unknown_args { |before, after| @positional = before + after }
        parser
      end

      # The options the command declares.
      def declared_options : Array(Option)
        build_parser.declared
      end

      private def parse_declared(args : Array(String)) : Nil
        @usage_problem = nil
        @help_requested = false
        @json = false
        @positional = [] of String
        parser = build_parser
        @parser = parser
        parser.parse(args.dup)
      rescue ex : OptionParser::Exception | ArgumentError
        @usage_problem = ex.message
      end

      # The help of a command that declares its options.
      def help_text : String
        String.build do |text|
          text << (@parser || build_parser)
          notes = help_notes.strip
          text << "\n\n" << notes unless notes.empty?
          unless examples.empty?
            text << "\n\nExamples:"
            examples.each { |example| text << "\n  " << example }
          end
        end
      end

      # What the CLI answers before running the command: the help for `--help`, a usage error (exit code 2) for
      # an option the command does not know or a value it refuses. nil lets the command run.
      def preflight : Result?
        if @help_requested
          stdout.puts help_text
          return success
        end
        if problem = @usage_problem
          return usage_error("#{problem}. Run 'azu #{name} --help' for the options.")
        end
        nil
      end

      # Asks before a destructive step and answers nil to go on. `assumed` is the command's `--force`/`--yes`.
      # Without a terminal nobody can answer, so the command ends as a usage error (exit code 2) instead of
      # waiting on stdin: a script or an agent passes the flag.
      protected def confirmation(question : String, assumed : Bool, flags : String = "--force (or --yes)") : Result?
        return if assumed
        return usage_error("Confirmation required: #{question} Pass #{flags} to run without a prompt.") unless STDIN.tty?

        STDERR.print "#{question} [y/N]: "
        return if STDIN.gets.try(&.strip.downcase.starts_with?("y"))
        Result.error("Cancelled")
      end

      # Reads the arguments against the declared options. What was wrong with them is answered by `preflight`.
      def parse_args(args : Array(String))
        @all_args = args.dup
        parse_declared(args)
        @args = @positional.dup
      end

      # Get argument at index
      def get_arg(index : Int32) : String?
        @all_args[index]?
      end

      # Get all arguments (including flags)
      def get_args : Array(String)
        @all_args
      end

      # Success result
      def success(message : String = "") : Result
        Result.success(message)
      end

      # Invalid usage (an unknown option, a bad value): exit code 2. The CLI prints the message.
      def usage_error(message : String) : Result
        Result.error(message, AzuCLI::Config::EXIT_INVALID_USAGE)
      end

      # The value of `--long value`, `--long=value` or `-s value` as given: "" when the option has no value
      # (it ends the arguments or another option follows), nil when it is absent.
      def value_option(long : String, short : String? = nil) : String?
        @all_args.each_with_index do |arg, index|
          return arg.split("=", 2)[1] if arg.starts_with?("--#{long}=")
          next unless arg == "--#{long}" || (short && arg == "-#{short}")

          following = @all_args[index + 1]?
          return following && !following.starts_with?("-") ? following : ""
        end
        nil
      end

      # Error result
      def error(message : String) : Result
        Logger.error(message)
        Result.error(message).tap(&.reported = true)
      end

      # Error result with category
      def error(message : String, category : String) : Result
        Logger.error("[#{category}] #{message}")
        Result.error(message).tap(&.reported = true)
      end

      # Handle error with proper logging and optional exit
      def handle_error(
        message : String,
        category : String = Config::ErrorCategory::UNKNOWN,
        severity : Int32 = Config::ErrorSeverity::ERROR,
        exit_code : Int32 = Config::EXIT_FAILURE,
        should_exit : Bool = false,
      ) : Result
        # Format error message with category if provided
        formatted_message = category == Config::ErrorCategory::UNKNOWN ? message : "[#{category}] #{message}"

        # Log based on severity
        case severity
        when Config::ErrorSeverity::DEBUG
          Logger.debug(formatted_message) if AzuCLI::Config.instance.debug_mode
        when Config::ErrorSeverity::INFO
          Logger.info(formatted_message)
        when Config::ErrorSeverity::WARN
          Logger.warn(formatted_message)
        when Config::ErrorSeverity::ERROR
          Logger.error(formatted_message)
        when Config::ErrorSeverity::FATAL
          Logger.fatal(formatted_message)
        end

        # Exit if requested or if fatal
        if should_exit || severity == Config::ErrorSeverity::FATAL
          # In debug mode, raise exception for better stack traces
          if AzuCLI::Config.instance.debug_mode
            raise Exception.new(formatted_message)
          else
            exit(exit_code)
          end
        end

        Result.error(message).tap(&.reported = true)
      end

      # Handle warning (logs but doesn't fail)
      def warning(message : String, category : String = Config::ErrorCategory::UNKNOWN)
        formatted_message = category == Config::ErrorCategory::UNKNOWN ? message : "[#{category}] #{message}"
        Logger.warn(formatted_message)
      end
    end
  end
end
