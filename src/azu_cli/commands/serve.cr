require "./base"
require "file_utils"

module AzuCLI
  module Commands
    # Development server with hot reloading
    class Serve < Base
      # The defaults come from the project's .env (loaded at startup); the flags below override them.
      property port : Int32 = ENV["PORT"]?.try(&.to_i?) || AzuCLI::Config::Ports::DEV_SERVER
      # nil leaves HOST to the app: azu binds 127.0.0.1 in development and 0.0.0.0 in other environments
      property host : String? = ENV["HOST"]?.presence
      property environment : String = ENV["CRYSTAL_ENV"]?.presence || "development"
      property watch : Bool = true
      property verbose : Bool = false
      property reload_delay : Float64 = 0.5

      @server_process : Process?
      @stderr_tail : StderrTail?

      # The last lines of a stream, read as they come so the writer never waits for a reader.
      class StderrTail
        LINES = 10
        @lines = Deque(String).new
        @lock = Mutex.new

        def self.follow(io : IO) : StderrTail
          tail = new
          spawn(name: "serve-stderr") { tail.drain(io) }
          tail
        end

        def drain(io : IO) : Nil
          io.each_line { |line| add(line) }
        rescue IO::Error
        end

        def add(line : String) : Nil
          @lock.synchronize do
            @lines << line
            @lines.shift if @lines.size > LINES
          end
        end

        def text : String
          @lock.synchronize { @lines.join("\n") }
        end
      end

      @last_reload : Time = Time.utc
      @watched_patterns : Array(String) = AzuCLI::Config.instance.watch_patterns

      def initialize
        super("serve", "Start development server with hot reloading")
      end

      def declares_options? : Bool
        true
      end

      def supports_json? : Bool
        false
      end

      # `-h` is the host here, as it always was.
      protected def short_help? : Bool
        false
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("-p PORT", "--port PORT", "Port (default: PORT, else #{AzuCLI::Config::Ports::DEV_SERVER})") do |value|
          @port = value.to_i? || raise ArgumentError.new("Invalid port: #{value}")
        end
        parser.on("-h HOST", "--host HOST", "Address to bind (default: HOST, else the app's own)") { |value| @host = value }
        parser.on("-e NAME", "--env NAME", "Environment (default: CRYSTAL_ENV, else development)") { |value| @environment = value }
        parser.on("--no-watch", "Do not rebuild and restart when a file changes") { @watch = false }
        parser.on("-v", "--verbose", "Show the app's own output") { @verbose = true }
      end

      def execute : Result
        Logger.info("🚀 Starting Azu development server...")
        Logger.info("Environment: #{@environment}")
        server_lines.each { |line| Logger.info(line) }
        Logger.info("Hot reloading: #{@watch ? "enabled" : "disabled"}")
        puts ""

        # Compile and start server initially
        unless compile_application
          return error("Initial compilation failed")
        end

        start_server

        if @watch
          Logger.info("👀 Watching for file changes...")
          Logger.info("Press Ctrl+C to stop the server")
          puts ""

          watch_files
        else
          wait_for_server
        end

        success("Server stopped")
      rescue ex
        Logger.info("\n🛑 Stopping development server...")
        stop_server
        error("Server error: #{ex.message}")
      end

      private def compile_application : Bool
        Logger.info("📦 Compiling application...")

        output = IO::Memory.new
        error = IO::Memory.new

        start_time = Time.instant

        status = Process.run(
          "shards",
          ["build", "--production"],
          output: output,
          error: error
        )

        duration = (Time.instant - start_time).total_seconds

        if status.success?
          Logger.info("✅ Compilation successful! (#{duration.round(2)}s)")
          true
        else
          Logger.error("❌ Compilation failed!")
          puts ""
          puts "=" * 60
          puts "COMPILATION ERROR DETAILS:"
          puts "=" * 60
          puts error.to_s
          puts "=" * 60
          puts ""
          false
        end
      rescue ex
        Logger.error("❌ Compilation error: #{ex.message}")
        puts ""
        puts "=" * 60
        puts "COMPILATION EXCEPTION DETAILS:"
        puts "=" * 60
        puts ex.message
        if ex.backtrace?
          puts ""
          puts "Backtrace:"
          puts ex.backtrace.join("\n")
        end
        puts "=" * 60
        puts ""
        false
      end

      ALL_INTERFACES = {"0.0.0.0", "::", "0:0:0:0:0:0:0:0"}

      # Where the app will listen, for the banner (the app's own is piped away without --verbose). Without a host the
      # app decides as azu does: loopback in development, all interfaces elsewhere. Only the report is computed here.
      def server_lines : Array(String)
        host = (@host || default_host).strip("[]")
        return ["Server: http://#{url_host(host)}:#{@port}"] unless ALL_INTERFACES.includes?(host)

        ["Server: http://localhost:#{@port}", "Listening on all interfaces (#{host}): reachable from other machines"]
      end

      private def default_host : String
        @environment.strip.downcase == "development" ? "127.0.0.1" : "0.0.0.0"
      end

      private def url_host(host : String) : String
        host.includes?(':') ? "[#{host}]" : host
      end

      # The environment added to the app's. HOST only when the user set it (ENV or --host).
      def child_env : Hash(String, String)
        env = {"PORT" => @port.to_s, "CRYSTAL_ENV" => @environment, "AZU_ENV" => @environment}
        @host.try { |host| env["HOST"] = host }
        env
      end

      private def start_server
        stop_server if @server_process

        env = child_env

        binary_name = get_binary_name
        # Without --verbose the app's stdout is discarded, never left in a pipe nobody reads (the app would
        # block on its next write once the pipe is full), and the end of its stderr is kept for `report_early_exit`.
        process = Process.new(
          "./bin/#{binary_name}",
          env: env,
          output: @verbose ? Process::Redirect::Inherit : Process::Redirect::Close,
          error: @verbose ? Process::Redirect::Inherit : Process::Redirect::Pipe
        )
        @server_process = process
        @stderr_tail = @verbose ? nil : StderrTail.follow(process.error)

        # Give server a moment to start
        sleep(0.5.seconds)

        if process = @server_process
          if process.exists?
            Logger.info("🌐 Server started (PID: #{process.pid})")
          else
            Logger.error("Server process failed to start")
            report_early_exit(process)
          end
        end
      rescue ex
        Logger.error("Failed to start server: #{ex.message}")
      end

      # The last lines the server wrote to stderr before it died (a missing CSRF_SECRET in production, a port in use, ...).
      private def report_early_exit(process : Process)
        return if @verbose # the output is already on the terminal

        message = @stderr_tail.try(&.text) || ""
        Logger.error(message) unless message.empty?
      end

      private def stop_server
        if process = @server_process
          if process.exists?
            Logger.info("🛑 Stopping server (PID: #{process.pid})...")
            process.terminate
            sleep(0.5.seconds)
            process.signal(Signal::KILL) if process.exists?
            process.wait rescue nil
          end
          @server_process = nil
        end
      end

      private def restart_server
        Logger.info("🔄 Restarting server...")
        stop_server
        start_server
      end

      private def watch_files
        # Simple file watching using polling
        # In production, you might want to use inotify or similar

        file_mtimes = {} of String => Time

        # Initial scan
        scan_files(file_mtimes)

        loop do
          begin
            sleep(0.5.seconds)

            changed_files = detect_changes(file_mtimes)

            unless changed_files.empty?
              # Debounce: don't reload too frequently
              time_since_last = Time.utc - @last_reload
              if time_since_last.total_seconds < @reload_delay
                next
              end

              Logger.info("📝 File changed: #{changed_files.first}")
              changed_files[1..-1].each do |file|
                Logger.info("           and: #{file}") if @verbose
              end

              if compile_application
                restart_server
                @last_reload = Time.utc
              else
                Logger.warn("⚠️  Keeping previous version running due to compilation errors")
              end

              puts ""
            end
          rescue ex
            Logger.error("❌ File watcher error: #{ex.message}")
            if @verbose
              puts ""
              puts "=" * 60
              puts "FILE WATCHER ERROR DETAILS:"
              puts "=" * 60
              puts ex.message
              if ex.backtrace?
                puts ""
                puts "Backtrace:"
                puts ex.backtrace.join("\n")
              end
              puts "=" * 60
              puts ""
            end
            sleep(1.second)
          end
        end
      end

      private def scan_files(mtimes : Hash(String, Time))
        @watched_patterns.each do |pattern|
          Dir.glob(pattern).each do |file|
            next unless File.file?(file)
            mtimes[file] = File.info(file).modification_time
          end
        end
      rescue ex
        Logger.warn("Error scanning files: #{ex.message}") if @verbose
      end

      private def detect_changes(mtimes : Hash(String, Time)) : Array(String)
        changed = [] of String

        @watched_patterns.each do |pattern|
          Dir.glob(pattern).each do |file|
            next unless File.file?(file)

            current_mtime = File.info(file).modification_time

            if !mtimes.has_key?(file) || mtimes[file] != current_mtime
              changed << file
              mtimes[file] = current_mtime
            end
          end
        end

        # Check for deleted files
        mtimes.keys.each do |file|
          unless File.exists?(file)
            changed << file
            mtimes.delete(file)
          end
        end

        changed
      rescue ex
        Logger.warn("Error detecting changes: #{ex.message}") if @verbose
        [] of String
      end

      private def wait_for_server
        if process = @server_process
          process.wait
        end
      end

      private def get_binary_name : String
        return "server" unless File.exists?("./shard.yml")

        begin
          shard_yml = YAML.parse(File.read("./shard.yml"))
          targets = shard_yml["targets"]?

          if targets && targets.is_a?(YAML::Any)
            # Get the first (and typically only) target name
            first_key = targets.as_h.keys.first?
            first_key ? first_key.as_s : "server"
          else
            "server"
          end
        rescue
          "server"
        end
      end
    end
  end
end
