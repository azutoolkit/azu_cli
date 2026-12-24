require "../generate_plan"
require "./release"

module AzuCLI
  module SelfUpdate
    # The line a command ends with when a newer release exists. It costs the command no waiting: the line comes from
    # the answer kept in `$XDG_STATE_HOME/azu/latest-release`, and once a day a detached curl asks GitHub again, for
    # the next command to read. Only for a person at a terminal, and never with AZU_NO_UPDATE_CHECK set.
    class Notice
      INTERVAL = 24.hours

      # `update` answers this itself; the others write for a program.
      SILENT_COMMANDS = {"update", "mcp", "completion"}
      # Set by the person, by CI, or by the azu that runs this one.
      SILENCING_VARIABLES = {"AZU_NO_UPDATE_CHECK", "CI", "AZU_QUIET", "AZU_CONTROL", "AZU_GENERATE_SHADOW"}

      def self.after(command : String, args : Array(String)) : Nil
        new(File.join(Undo.state_root, "latest-release")).show(command, args)
      end

      def initialize(@path : String, @env : Hash(String, String) = ENV.to_h, @terminal : Bool = STDOUT.tty? && STDERR.tty?,
                     @output : IO = STDERR, @current : String = VERSION, @ask : String -> Nil = ->Notice.ask(String))
      end

      def show(command : String, args : Array(String)) : Nil
        return unless wanted?(command, args)

        if (latest = known_version) && Release.newer?(latest, @current)
          @output.puts "azu #{latest} is available (you have #{@current}). Run: azu update"
        end
        @ask.call(@path) if stale?
      rescue IO::Error
        # A state directory that cannot be read or written is no reason to say anything
      end

      def wanted?(command : String, args : Array(String)) : Bool
        return false unless @terminal
        return false if SILENT_COMMANDS.includes?(command)
        return false if SILENCING_VARIABLES.any? { |name| @env[name]?.presence }
        !for_a_program?(args)
      end

      private def for_a_program?(args : Array(String)) : Bool
        mode = @env["AZU_UI"]?
        args.each_with_index do |arg, index|
          return true if arg == "--json"
          mode = args[index + 1]? if arg == "--ui"
          mode = arg.lchop("--ui=") if arg.starts_with?("--ui=")
        end
        {"json", "plain"}.includes?(mode)
      end

      private def known_version : String?
        Release.version_from(File.read(@path)) if File.file?(@path)
      end

      private def stale? : Bool
        info = File.info?(@path)
        info.nil? || Time.utc - info.modification_time >= INTERVAL
      end

      # Starts curl with the file as its output and does not wait. Opening the file dates it, so an offline machine
      # asks once a day too.
      def self.ask(path : String) : Nil
        Dir.mkdir_p(File.dirname(path), 0o700)
        File.open(path, "w", 0o600) do |file|
          Process.new("curl", Release.latest_arguments(5), input: Process::Redirect::Close, output: file, error: Process::Redirect::Close)
        end
      end
    end
  end
end
