require "./base"
require "../dev_server/mission_control"
require "../remote/monitor"

module AzuCLI::Commands
  class Connect < Base
    def initialize
      super("connect", "Look at production from this machine, read-only: a HUD of metrics, or the dev dashboard")
    end

    @ssh = ""
    @snapshot = ""
    @dashboard = false
    @url : String? = nil
    @port = 7070
    @person : String? = nil
    @key : String? = nil
    @reason = ""
    @ticket : String? = nil
    @minutes = 60
    @approval : String? = nil

    # Whether a person is at the keyboard, and what they type; replaced in specs.
    property terminal : Proc(Bool) = -> { STDIN.tty? }
    property input : IO = STDIN

    def supports_json? : Bool
      false
    end

    protected def usage_arguments : String
      "--ssh USER@HOST (--snapshot PATH | --dashboard --reason TEXT) [options]"
    end

    protected def options(parser : OptionParser) : Nil
      parser.on("--ssh TARGET", "The SSH destination, such as monitor@production") { |value| @ssh = value }
      parser.on("--snapshot PATH", "The snapshot file on the host, such as /run/azu/monitor.json") { |value| @snapshot = value }
      parser.on("--dashboard", "The dev dashboard of an app with azu/dev/remote, after somebody approved it") { @dashboard = true }
      parser.on("--reason TEXT", "With --dashboard: why you want to look") { |value| @reason = value }
      parser.on("--minutes N", "With --dashboard: for how long (default: 60)") { |value| @minutes = whole(value, "--minutes") }
      parser.on("--ticket TEXT", "With --dashboard: the ticket or incident this is about") { |value| @ticket = value }
      parser.on("--as NAME", "With --dashboard: your name in the app's list (default: your user name)") { |value| @person = value }
      parser.on("--key PATH", "With --dashboard: your Ed25519 SSH key (default: ~/.ssh/id_ed25519_sk or id_ed25519)") { |value| @key = value }
      parser.on("--approval FILE", "With --dashboard: read the approval from a file instead of asking") { |value| @approval = value }
      parser.on("--remote-port PORT", "With --dashboard: the port of the listener on the host (default: 7070)") { |value| @port = whole(value, "--remote-port") }
      parser.on("--url URL", "With --dashboard, in place of --ssh: the listener behind a VPN or a port-forward") { |value| @url = value }
    end

    def execute : Result
      return usage_error("azu connect takes no arguments (got #{positional.join(" ")})") unless positional.empty?
      return dashboard if @dashboard
      target = Remote::Target.new(@ssh, @snapshot)
      target.validate!
      terminal = UI::Terminal.detect
      return error("azu connect needs an interactive terminal") unless terminal.interactive? && STDIN.tty?
      # No project boot, .env, catalog, compiler, interpreter or local runner.
      classic = DevServer::Hud.new(target.host, "", "production", "SSH snapshots", commands: [] of DevServer::Control::Command)
      screen = DevServer::MissionControl.new(classic, target.host, terminal.reduced_motion?, read_only: true)
      program = UI::Program.new(screen, terminal, UI::FullScreenRenderer.new(terminal.output))
      monitor = Remote::Monitor.new(Remote::Reader.new(target), ->(message : UI::Message) { program.send(message) })
      Termination.with(-> { monitor.stop }, exit_code: 0) do
        monitor.start
        program.run
      ensure
        monitor.stop
      end
      success
    rescue ex : ArgumentError
      usage_error(ex.message || "Invalid connection options")
    rescue ex : IO::Error
      error("Connection failed: #{ex.message}")
    end

    protected def help_notes : String
      <<-HELP
        With --snapshot: a HUD of metrics. Verified SSH host keys and key-based authentication are required; no remote
        commands. Configure a restricted monitoring key and snapshot publisher; see docs/command-reference/azu-connect.md.

        With --dashboard: prints a request, which somebody else signs with azu approve. Paste their answer, and open the
        link it prints. The approval works again until its time is over; without your SSH key it is worth nothing.
        Ctrl-C ends the session.
        HELP
    end

    def examples : Array(String)
      ["azu connect --ssh monitor@production --snapshot /run/azu/monitor.json",
       "azu connect --dashboard --ssh azu-production --reason \"Checkout answers 500\" --minutes 30",
       "azu connect --dashboard --url http://127.0.0.1:7070 --reason \"Slow queries\" --ticket OPS-7"]
    end
  end
end

require "./connect/dashboard"
