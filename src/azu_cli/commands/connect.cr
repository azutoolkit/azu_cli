require "./base"
require "../dev_server/mission_control"
require "../remote/monitor"
require "./dashboard_person"

module AzuCLI::Commands
  class Connect < Base
    include DashboardPerson

    def initialize
      super("connect", "Look at production from this machine: the dev dashboard, or a HUD of metrics")
    end

    @snapshot = ""
    @dashboard = false
    @edit = false
    @reason = ""
    @ticket : String? = nil
    @minutes : Int32? = nil
    @approval : String? = nil
    @open = true

    def role : String
      "asker"
    end

    def supports_json? : Bool
      false
    end

    protected def usage_arguments : String
      "[APP] [options]"
    end

    protected def options(parser : OptionParser) : Nil
      parser.on("--edit", "Ask for changes too, such as running a task: you sign each one here before it is made") { @edit = true }
      parser.on("--reason TEXT", "Why you want to look, which the app writes down (asked for otherwise)") { |value| @reason = value }
      parser.on("--minutes N", "For how long (default: 60, with --edit 30)") { |value| @minutes = whole(value, "--minutes") }
      parser.on("--ticket TEXT", "The ticket or incident this is about") { |value| @ticket = value }
      person_options(parser)
      parser.on("--no-open", "Print the link instead of opening the browser") { @open = false }
      parser.on("--approval FILE", "Read the approval from a file instead of asking") { |value| @approval = value }
      parser.on("--ssh TARGET", "The SSH destination, such as monitor@production; the same as APP") { |value| @ssh = value }
      parser.on("--url URL", "In place of --ssh: the listener behind a VPN or a port-forward; the same as APP") { |value| @url = value }
      parser.on("--remote-port PORT", "The port of the listener on the host (default: 7070)") { |value| @port = whole(value, "--remote-port") }
      parser.on("--dashboard", "The dev dashboard, which is what you get without --snapshot") { @dashboard = true }
      parser.on("--snapshot PATH", "With --ssh: a HUD of the metrics in this file on the host, such as /run/azu/monitor.json") { |value| @snapshot = value }
    end

    def execute : Result
      return usage_error("--snapshot only looks: leave --edit out") if @edit && !@snapshot.empty?
      return dashboard if @dashboard || @setup || @snapshot.empty?
      return usage_error("--snapshot takes the host as --ssh (got #{positional.join(" ")})") unless positional.empty?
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
        Shows the dev dashboard of a deployed app in your browser. It asks why you look, signs with your SSH key, and
        remembers the app. Ctrl-C ends the session. APP is an SSH host, an https address, or the name of an app you went to
        before. When the app has no dashboard yet, or does not know your key, it prints the one setting the app needs.

        An app can want somebody else to approve. Then send the message it prints to one of its approvers, who runs azu
        approve, copy their answer and press Enter. The approval works again until its time is over.

        It is read-only without --edit. With it, the page can ask for the changes that the app allows (REMOTE_DASHBOARD_EDIT).
        Each one is shown here in full, and made only when you answer y: your SSH key signs it, and the app records it. Where
        an app has approvers, one of them signs in place of you.

        With --snapshot: a HUD of metrics. Verified SSH host keys and key-based authentication are required; no remote
        commands. Configure a restricted monitoring key and snapshot publisher; see docs/command-reference/azu-connect.md.
        HELP
    end

    def examples : Array(String)
      ["azu connect deploy@app-1.example.com", "azu connect", "azu connect ledger --reason \"Checkout answers 500\" --minutes 30",
       "azu connect ledger --edit",
       "azu connect --url http://127.0.0.1:7070 --ticket OPS-7", "azu connect --ssh monitor@production --snapshot /run/azu/monitor.json"]
    end
  end
end

require "./connect/dashboard"
require "./connect/edit"
