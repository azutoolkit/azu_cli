require "./base"
require "../joobq/controller"

module AzuCLI::Commands
  class JoobQ < Base
    def initialize
      super("joobq", "Manage JoobQ queues, workflow executions and dead letters")
    end

    @boot = "src/initializers/joobq.cr"

    def declares_options? : Bool
      true
    end

    def supports_json? : Bool
      false
    end

    protected def options(parser : OptionParser) : Nil
      parser.on("--boot PATH", "The file that configures JoobQ (default: #{@boot})") { |value| @boot = value }
    end

    def execute : Result
      return usage_error("azu joobq takes no arguments (got #{positional.join(" ")})") unless positional.empty?
      boot = @boot
      return error("JoobQ boot file not found: #{boot}. Use --boot PATH (configure stores, do not start workers).") unless File.file?(boot)
      terminal = AzuCLI::UI::Terminal.detect
      unless terminal.tty? && STDIN.tty? && terminal.interactive?
        return error("azu joobq requires an interactive terminal")
      end
      AzuCLI::JoobQDashboard::ProcessSource.open(boot) do |source|
        controller : AzuCLI::JoobQDashboard::Controller? = nil
        screen = AzuCLI::JoobQDashboard::Screen.new(->(id : String) { controller.try(&.replay(id)); nil })
        program = AzuCLI::UI::Program.new(screen, terminal, AzuCLI::UI::FullScreenRenderer.new(terminal.output))
        running = AzuCLI::JoobQDashboard::Controller.new(source, ->(event : AzuCLI::UI::Message) { program.send(event) })
        controller = running
        begin
          {Signal::INT, Signal::TERM, Signal::HUP}.each do |signal|
            signal.trap do
              program.events.send(AzuCLI::UI::Key.new(AzuCLI::UI::KeyCode::CtrlC)) rescue nil
            end
          end
          running.start
          program.run
        ensure
          running.stop
        end
      end
      success
    rescue ex
      error("JoobQ dashboard failed: #{ex.message}")
    end

    protected def help_notes : String
      <<-HELP
      The boot file configures JoobQ and optional workflow/history adapters without starting workers.
      1-3 tabs; Tab switches pane; arrows/PgUp/PgDn scroll; r then y replays a selected dead letter.
      Needs an interactive terminal; `azu jobs:status --json` is the same data for a script.
      HELP
    end
  end
end
