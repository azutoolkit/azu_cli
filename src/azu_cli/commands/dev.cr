require "./base"
require "../dev_server/changes"
require "../dev_server/watcher"
require "../dev_server/runner"
require "../dev_server/telemetry"
require "../dev_server/snapshot_export"
require "../dev_server/hud"
require "../dev_server/mission_control"
require "../joobq/controller"
require "../native_app"

module AzuCLI
  module Commands
    # Runs the app and keeps it current: rebuilds (non-release) when sources change and restarts the app.
    class Dev < Base
      DEFAULT_PORT        = AzuCLI::Config::Ports::DEV_SERVER
      DEFAULT_DEBOUNCE_MS = 300
      DEFAULT_INTERVAL_MS = 250

      alias Child = AzuCLI::DevServer::Child
      alias Events = AzuCLI::DevServer::Events

      # nil: leave it to the app's environment (the shell, the .env files, the app's default)
      getter port : Int32? = nil
      getter host : String? = nil
      getter environment : String? = nil
      getter debounce : Time::Span = DEFAULT_DEBOUNCE_MS.milliseconds
      getter interval : Time::Span = DEFAULT_INTERVAL_MS.milliseconds
      # rich (the dashboard) or plain (lines); nil: the dashboard on a terminal of at least 60x16, lines otherwise.
      getter ui_mode : String? = nil

      # How the app is built; replaced in specs.
      class_property builder : String -> AzuCLI::DevServer::Builder = ->(target : String) { AzuCLI::DevServer::Builder.new("shards", ["build", target]) }

      @child : Child?
      @vite : Child?
      @builder : AzuCLI::DevServer::Builder?
      @stopping = false
      @lock = Mutex.new
      @hud : UI::Program?
      @control : AzuCLI::DevServer::Control::Runner?
      @rebuild_requested = false
      @native : NativeApp?

      # How the desktop window is built; replaced in specs.
      class_property window_builder : NativeApp -> AzuCLI::DevServer::Builder = ->(app : NativeApp) do
        AzuCLI::DevServer::Builder.new("cargo", ["build", "--manifest-path", app.path("Cargo.toml")],
          NativeApp.cargo_environment.merge({"TAURI_CONFIG" => app.development_settings}))
      end

      def initialize
        super("dev", "Run the app, rebuilding and restarting it when the code changes")
      end

      # The options as given, by long name.
      @given = {} of String => String

      def supports_json? : Bool
        false
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--port PORT", "PORT for the app (default: your environment or .env, else the app's 4000)") { |value| @given["port"] = value }
        parser.on("--host HOST", "HOST for the app (default: your environment or .env, else the app's)") { |value| @given["host"] = value }
        parser.on("--env NAME", "CRYSTAL_ENV for the app (default: your environment or .env, else development)") { |value| @given["env"] = value }
        parser.on("--debounce MS", "Quiet time before a change is acted on (default #{DEFAULT_DEBOUNCE_MS})") { |value| @given["debounce"] = value }
        parser.on("--interval MS", "Polling interval (default #{DEFAULT_INTERVAL_MS})") { |value| @given["interval"] = value }
        parser.on("--native", "Run the app in its desktop window instead of on a port (azu generate native)") { @native = NativeApp.new }
        parser.on("--snapshot PATH", "Export telemetry atomically in a private directory for MCP") { |value| @given["snapshot"] = value }
      end

      def parse_args(args : Array(String))
        @given.clear
        @native = nil
        super
      end

      def execute : Result
        return usage_error("azu dev takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        if failure = read_options
          return usage_error(failure)
        end
        return Result.error("shard.yml not found: run 'azu dev' in the root of an Azu project") unless File.exists?("shard.yml")

        if problem = @native.try(&.problem)
          return Result.error(problem)
        end

        target = Utils.binary_name
        if (native = @native) && !build_window(native)
          return Result.error("The desktop window could not be built: cargo's output is above")
        end
        attach_child(target)
        attach_vite
        if @given.has_key?("snapshot")
          exporter = AzuCLI::DevServer::SnapshotExport.new(@given["snapshot"])
          receiver = AzuCLI::DevServer::TelemetryServer.new
          @telemetry = receiver
          @child.try { |child| child.env["AZU_TELEMETRY_SOCKET"] = receiver.path }
          receiver.start do |data|
            exporter.write(data)
            emit(Events::Telemetry.new(data))
          end
        end
        return run_dashboard(target) if dashboard?

        trap_termination
        announce(target)
        serve(target)
      ensure
        @telemetry.try(&.stop)
      end

      # Builds the window once. Later runs only check that nothing changed, which takes a second.
      private def build_window(app : NativeApp) : Bool
        app.lock_dependencies
        Logger.info("Building the desktop window (the first time takes some minutes)...") unless File.exists?(app.debug_program)
        self.class.window_builder.call(app).build.success
      end

      # The dashboard runs when a person is watching: a terminal on both ends, big enough, not CI, not --ui plain.
      def dashboard? : Bool
        mode = @ui_mode || ENV["AZU_UI"]?.presence
        return false if mode == "plain" || mode == "json"

        terminal = UI::Terminal.detect
        columns, rows = terminal.size
        wanted = {"rich", "mission"}.includes?(mode) ? terminal.tty? : UI::Reporter.rich?(terminal)
        wanted && STDIN.tty? && terminal.interactive? && columns >= 60 && rows >= 16
      end

      @telemetry : AzuCLI::DevServer::TelemetryServer?

      @jobs_controller : AzuCLI::JoobQDashboard::Controller?
      @jobs_opening = false

      private def open_jobs : Nil
        return if @jobs_opening || @jobs_controller
        @jobs_opening = true
        spawn do
          boot = "src/initializers/joobq.cr"
          raise "No JoobQ initializer; run azu generate joobq" unless File.file?(boot)
          emit(AzuCLI::JoobQDashboard::Notice.new("Compiling application JoobQ adapter"))
          File.open(File::NULL, "w") do |output|
            AzuCLI::JoobQDashboard::ProcessSource.open(boot, output: output) do |source|
              unless @stopping
                controller = AzuCLI::JoobQDashboard::Controller.new(source, ->(event : UI::Message) { emit(event) })
                @jobs_controller = controller
                controller.start
                until @stopping
                  sleep 250.milliseconds
                end
                controller.stop
              end
            end
          end
        rescue ex
          emit(AzuCLI::JoobQDashboard::Notice.new("Unavailable: #{ex.message}; use azu joobq for compiler diagnostics")) unless @stopping
        ensure
          @jobs_opening = false
        end
      end

      private def run_dashboard(target : String) : Result
        terminal = UI::Terminal.detect
        telemetry = @telemetry || AzuCLI::DevServer::TelemetryServer.new
        control = AzuCLI::DevServer::Control::Runner.new(->(message : UI::Message) { emit(message) })
        @control = control
        app_file = "./src/#{Utils.project_name}.cr"
        evaluator = AzuCLI::DevServer::Console::Evaluator.new(->(message : UI::Message) { emit(message) }, app_file,
          on_busy: ->(busy : Bool) { control.paused = busy; nil })
        workspace = AzuCLI::DevServer::Hud.new(target, @native ? "window" : (@port || ENV["PORT"]? || DEFAULT_PORT).to_s, @environment || ENV["CRYSTAL_ENV"]? || "development",
          "watching src, config · poll #{@interval.total_milliseconds.to_i} ms", on_rebuild: -> { @rebuild_requested = true; nil }, branch: git_branch,
          on_control: ->(command : AzuCLI::DevServer::Control::Command) { control.enqueue(command); nil },
          history: AzuCLI::DevServer::Console::History.for_project,
          on_eval: ->(snippets : Array(AzuCLI::DevServer::Console::Snippet), prelude : Array(String), kept : Array(String), width : Int32) { evaluator.evaluate(snippets, prelude, kept, width); nil },
          on_prewarm: -> { evaluator.prewarm; nil },
          on_cancel_eval: -> { evaluator.cancel; nil },
          on_interpreter: ->(prelude : Array(String)) { run_interpreter(app_file, prelude); nil })
        screen = AzuCLI::DevServer::MissionControl.new(workspace, target, terminal.reduced_motion?,
          on_jobs: -> { open_jobs },
          on_replay: ->(id : String) { @jobs_controller.try(&.replay(id)); nil },
          on_command: ->(command : AzuCLI::DevServer::Control::Command) { control.enqueue(command) })
        program = UI::Program.new(screen, terminal, UI::FullScreenRenderer.new(terminal.output))
        @hud = program
        @child.try do |child|
          child.env["AZU_TELEMETRY_SOCKET"] = telemetry.path
          child.env["AZU_APP_NAME"] = target
          child.on_output = ->(line : String, error : Bool) { program.send(Events::LogLine.new(line, error)); nil }
        end
        @vite.try(&.on_output=(->(line : String, error : Bool) { program.send(Events::LogLine.new("vite | #{line}", error)); nil }))
        telemetry.start { |data| program.send(Events::Telemetry.new(data)) } unless @telemetry
        shutdown = -> do
          evaluator.stop
          @jobs_controller.try(&.stop)
          stop
          telemetry.stop
        end
        # The program gives the terminal back on a signal; this ends everything the dashboard started.
        scope = Termination.enter(exit_code: 0) { shutdown.call }
        control.start
        spawn { emit(AzuCLI::DevServer::Events::InterpreterProbe.new(Console.environment.interpreter?)) }
        spawn serve(target)
        spawn sample_memory(program)
        sample_jobs(program)
        begin
          program.run
        ensure
          shutdown.call
          Termination.clean_above(scope) # the JoobQ adapter's fiber does not get to run again
          Termination.leave(scope)
        end
        stdout.puts workspace.summary
        success
      end

      # `crystal i` with the app loaded and the Console panel's declarations, on the terminal the dashboard left to it.
      private def run_interpreter(app_file : String, prelude : Array(String)) : Nil
        script = Console.new.script(app_file, prelude)
        ScratchFile.with(".azu_console_", script, ignore_interrupt: true) do |path|
          STDOUT.puts "crystal i: loading #{app_file} (exit returns to azu dev)"
          Console.environment.run_interpreter(path, Dir.current)
        end
      rescue ex
        STDERR.puts "crystal i failed: #{ex.message}"
      end

      private def sample_memory(program : UI::Program) : Nil
        until @stopping
          app = @child.try(&.pid).try { |pid| AzuCLI::DevServer::Memory.rss(pid) }
          program.send(Events::RssSample.new(app, AzuCLI::DevServer::Memory.rss(Process.pid.to_i64)))
          sleep 1.second
        end
      end

      private def sample_jobs(program : UI::Program) : Nil
        queues = AzuCLI::DevServer::JobsSampler.queues
        return if queues.empty?

        sampler = AzuCLI::DevServer::JobsSampler.new(queues)
        spawn do
          until @stopping
            program.send(sampler.sample)
            sleep 2.seconds
          end
        end
      end

      private def git_branch : String?
        output = IO::Memory.new
        status = Process.run("git", ["rev-parse", "--abbrev-ref", "HEAD"], output: output, error: Process::Redirect::Close)
        status.success? ? output.to_s.strip.presence : nil
      rescue IO::Error
        nil
      end

      private def emit(message : UI::Message) : Nil
        @hud.try(&.send(message))
      end

      private def dashboard_running? : Bool
        !@hud.nil?
      end

      # nil when the options are fine, else why not.
      def read_options : String?
        if @native && (option = {"port", "host"}.find { |name| @given.has_key?(name) })
          return "--#{option} is for an app on a port; --native has none"
        end
        if @given.has_key?("port")
          port = positive("port", DEFAULT_PORT)
          return "--port must be a number between 1 and 65535" unless port && port <= 65535
          @port = port
        end

        debounce = positive("debounce", DEFAULT_DEBOUNCE_MS)
        interval = positive("interval", DEFAULT_INTERVAL_MS)
        return "--debounce must be a positive number of milliseconds" unless debounce
        return "--interval must be a positive number of milliseconds" unless interval
        @debounce = debounce.milliseconds
        @interval = interval.milliseconds
        if mode = value_option("ui")
          return "--ui must be rich, mission or plain" unless {"rich", "mission", "plain"}.includes?(mode)
          @ui_mode = mode
        end
        @host = @given["host"] if @given.has_key?("host")
        @environment = @given["env"] if @given.has_key?("env")
        nil
      end

      private def positive(name : String, default : Int32) : Int32?
        return default unless @given.has_key?(name)

        value = @given[name].to_i?
        value && value > 0 ? value : nil
      end

      def attach_child(target : String) : Child
        program = File.join(Dir.current, "bin", target)
        # The window starts the app itself, and ends it when it closes.
        if native = @native
          child = Child.new(native.debug_program, child_env.merge({"AZU_NATIVE_PROGRAM" => program}))
        else
          child = Child.new(program, child_env)
        end
        child.fresh_env = -> { DotEnv.current }
        @child = child
      end

      # Vite beside the app, for a project that has a vite.config.js (`azu new --frontend vite|inertia-*`). Its
      # plugin writes public/hot while it runs, which is how the app (azu/vite) finds the dev server; a file left
      # by a killed run would point the app at nothing, so it is removed first.
      def attach_vite(directory : String = Dir.current) : Child?
        return unless File.exists?(File.join(directory, "vite.config.js"))

        binary = File.join(directory, "node_modules", ".bin", "vite")
        unless File.exists?(binary)
          Logger.warn("vite.config.js found, but Vite is not installed: run `npm install` and start azu dev again")
          return
        end
        File.delete?(File.join(directory, "public", "hot"))
        @vite = Child.new(binary, {} of String => String, chdir: directory)
      end

      # The environment the flags add to the app's: they win over what the shell and the .env files (read again at
      # each start, `DotEnv.current`) say; without a flag nothing is overridden.
      def child_env : Hash(String, String)
        env = {} of String => String
        @port.try { |port| env["PORT"] = port.to_s }
        @host.try { |host| env["HOST"] = host }
        @environment.try { |name| env["CRYSTAL_ENV"] = name }
        env
      end

      private def announce(target : String)
        Logger.info("azu dev: watching src/, config/, shard.yml and .env* (polling every #{@interval.total_milliseconds.to_i} ms)")
        Logger.info("Source and config changes: build #{target} (not a release build) and restart. Template changes (public/templates): no rebuild, the app reloads them itself when template hot reload is on (the default in development; TEMPLATE_HOT_RELOAD=false turns it off, then restart with Ctrl-C and 'azu dev'). Changes to .env files restart without a build.")
        return Logger.info("App in its desktop window, without a port. Ctrl-C stops.") if @native
        Logger.info("App on port #{@port || ENV["PORT"]? || DEFAULT_PORT}. Ctrl-C stops.")
      end

      # Ends the child with the CLI: SIGINT and SIGTERM stop the app (it holds the port) and exit.
      private def trap_termination
        Termination.enter(exit_code: 0) do
          stop
          Logger.info("azu dev stopped")
        end
      end

      # Ends a build in progress and the app, and keeps a build that is finishing from starting a new app.
      def stop : Nil
        @stopping = true
        @control.try(&.stop)
        @builder.try(&.cancel)
        @lock.synchronize do
          @child.try(&.stop)
          @vite.try(&.stop)
        end
      end

      private def serve(target : String) : Result
        watcher = AzuCLI::DevServer::Watcher.new(Dir.current)
        batcher = AzuCLI::DevServer::Batcher.new(@debounce)
        # Before the first build: Vite is up long before the compiler is done, so the app's first page finds it.
        @vite.try(&.start) unless @stopping
        rebuild_and_restart(target, first: true)

        loop do
          sleep @interval
          break if @stopping
          if @rebuild_requested
            @rebuild_requested = false
            rebuild_and_restart(target)
          end
          report_exit
          batcher.add(watcher.poll, Time.instant)
          if plan = batcher.take(Time.instant)
            apply(plan, target)
          end
        end
        success
      end

      def apply(plan : AzuCLI::DevServer::Plan, target : String) : Nil
        if dashboard_running?
          emit(Events::Changed.new(plan.files, plan.action))
          case plan.action
          in .rebuild?             then rebuild_and_restart(target, plan.files)
          in .restart?             then restart
          in .templates?, .ignore? then nil
          end
          return
        end
        names = plan.files.first(3).join(", ") + (plan.files.size > 3 ? " and #{plan.files.size - 3} more" : "")
        case plan.action
        in .rebuild?   then Logger.info("Changed: #{names}"); rebuild_and_restart(target)
        in .restart?   then Logger.info("Changed: #{names}: restarting without a build"); restart
        in .templates? then Logger.info("Changed: #{names}: templates are not compiled, no rebuild; the running app reloads them when template hot reload is on")
        in .ignore?    then nil
        end
      end

      def rebuild_and_restart(target : String, files : Array(String) = [] of String, first : Bool = false) : Nil
        return if @stopping

        @control.try(&.building = true) # the control plane waits: its commands compile too
        dashboard_running? ? emit(Events::BuildStarted.new(files)) : Logger.info("Building #{target}...")
        builder = self.class.builder.call(target)
        builder.args << "--progress" if dashboard_running? && builder.command == "shards"
        @builder = builder
        builder.cancel if @stopping # stop() ran between the check above and the line before
        sink = dashboard_running? ? AzuCLI::DevServer::LineSink.new { |line| emit(Events::BuildLine.new(line)) } : STDERR
        result = builder.build(sink: sink)
        @builder = nil
        @control.try(&.building = false)
        if result.cancelled || @stopping
          nil # shutting down: neither a failure nor a restart
        elsif dashboard_running?
          emit(Events::BuildFinished.new(result.success, result.seconds, result.output))
          restart if result.success
        elsif result.success
          Logger.info("Built in #{result.seconds.round(1)}s")
          restart
        else
          Logger.error("Build failed after #{result.seconds.round(1)}s. #{keeping_message(first)}")
        end
      end

      private def keeping_message(first : Bool) : String
        pid = @child.try(&.pid)
        return "The app is not running; save a fix to build again." if first || pid.nil?

        "The previous build keeps running (pid #{pid}); save a fix to build again."
      end

      private def restart : Nil
        return if @stopping

        @lock.synchronize { @child.try(&.restart) unless @stopping }
        dashboard_running? ? emit(Events::AppStarted.new(@child.try(&.pid))) : Logger.info("App started (pid #{@child.try(&.pid)})")
      rescue ex : IO::Error
        dashboard_running? ? emit(Events::LogLine.new("Could not start the app: #{ex.message}", true)) : Logger.error("Could not start the app: #{ex.message}")
      end

      # "exited with code 1" or "was killed by SEGV" (a process that died from a signal has no exit code).
      def self.describe_exit(status : Process::Status) : String
        status.normal_exit? ? "exited with code #{status.exit_code}" : "was killed by #{status.exit_signal?}"
      end

      private def report_closed_window : Nil
        message = "The window was closed; save a change to open it again."
        dashboard_running? ? emit(Events::LogLine.new(message, false)) : Logger.info(message)
      end

      private def report_exit : Nil
        status = @child.try(&.exited)
        return unless status
        return report_closed_window if @native && status.success?

        if dashboard_running?
          emit(Events::AppExited.new(self.class.describe_exit(status)))
        else
          Logger.error("The app #{self.class.describe_exit(status)}; save a change to build and start it again.")
        end
      end

      protected def help_notes : String
        <<-HELP
          Builds the app (shards build, not a release build), runs it and watches for changes:

            src/**, config/**, shard.yml, shard.lock   build, then restart. A failed build keeps the previous app
                                                         running and prints the compiler's errors.
            public/templates/**                         no build, no restart: templates are read from disk and the
                                                         running app reloads them when template hot reload is on
                                                         (default in development).
            .env, .env.local, .env.<env>                restart without a build.

          Changes are collected until the files have been quiet for the debounce time. Files are polled
          (modification time and size); there is no file system event watcher. Ctrl-C or SIGTERM stops the
          app (and a build in progress) before the command exits. The app's output goes to the terminal as the app
          writes it. If the command itself is killed with SIGKILL nothing can stop the app: it keeps the port until you
          end it (its pid is printed when it starts).

          --ui is rich (the workspace HUD, the default on a terminal), mission (an alias for rich) or plain (lines).

          Exit codes: 0 stopped by Ctrl-C or SIGTERM, 1 not an Azu project, 2 invalid usage.
          --native runs the app in its desktop window (azu generate native). The window is built once, with cargo.
          Pages change in place through Vite; a rebuild of the app opens the window again. The window has its own
          data folder, and the app keeps the project's database and .env files.

          'azu serve' is the older command that builds with --production and also watches templates.
          Mission HUD: g generates code, : composes a local command, Enter reviews, y executes.
          Use 'azu connect --help' for a read-only production HUD over verified SSH.
          HELP
      end

      def examples : Array(String)
        ["azu dev", "azu dev --port 3000", "azu dev --debounce 800", "azu dev --native"]
      end
    end
  end
end
