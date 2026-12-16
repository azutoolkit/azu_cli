require "./base"

module AzuCLI
  module Commands
    # Test command with watch mode and coverage
    class Test < Base
      property watch : Bool = false
      property verbose : Bool = false
      property filter : String?

      def initialize
        super("test", "Run the project's specs (as CRYSTAL_ENV=test)")
      end

      # With --json the document is the run: counts and the failing examples.
      def native_json? : Bool
        true
      end

      protected def help_notes : String
        "With --json stdout is one document: {v, ok, exit_code, compiled, examples, failures, errors, pending,\n" \
        "duration_seconds, failed: [{file, line, description}]}; what crystal spec prints goes to stderr.\n" \
        "compiled is false when the specs did not build (the compiler's message is on stderr)."
      end

      def examples : Array(String)
        ["azu test", "azu test spec/models --filter User", "azu test --json"]
      end

      # What one run of the specs came to, read from what `crystal spec` printed.
      record Run, exit_code : Int32, examples : Int32?, failures : Int32, errors : Int32, pending : Int32,
        duration_seconds : Float64, failed : Array(NamedTuple(file: String, line: Int32, description: String)) do
        SUMMARY = /^(\d+) examples?, (\d+) failures?, (\d+) errors?, (\d+) pending/
        FAILED  = /^crystal spec (\S+?):(\d+) # (.*)$/

        def self.from(output : String, exit_code : Int32, duration_seconds : Float64) : Run
          plain = output.gsub(/\e\[[0-9;]*m/, "")
          failed = plain.lines.compact_map do |line|
            FAILED.match(line.strip).try { |match| {file: match[1], line: match[2].to_i, description: match[3]} }
          end
          counts = plain.lines.compact_map { |line| SUMMARY.match(line.strip) }.last?
          new(exit_code, counts.try(&.[1].to_i), counts.try(&.[2].to_i) || 0, counts.try(&.[3].to_i) || 0,
            counts.try(&.[4].to_i) || 0, duration_seconds.round(2), failed)
        end

        # No summary line means the specs never ran: they did not compile.
        def compiled? : Bool
          !examples.nil?
        end

        def to_json(json : JSON::Builder) : Nil
          json.object do
            json.field "v", 1
            json.field "ok", exit_code.zero?
            json.field "exit_code", exit_code
            json.field "compiled", compiled?
            json.field "examples", examples || 0
            json.field "failures", failures
            json.field "errors", errors
            json.field "pending", pending
            json.field "duration_seconds", duration_seconds
            json.field "failed", failed
          end
        end
      end

      protected def usage_arguments : String
        "[options] [spec paths]"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("-w", "--watch", "Run again when a watched file changes") { @watch = true }
        parser.on("-f TEXT", "--filter TEXT", "Run the examples whose description contains TEXT") { |text| @filter = text }
        parser.on("-v", "--verbose", "Print each example's description") { @verbose = true }
      end

      # The spec files or directories to run; none runs the whole suite.
      def paths : Array(String)
        positional
      end

      def execute : Result
        return usage_error("--watch runs until stopped and has no one document: leave out --json") if @watch && json?
        return run_as_document if json?
        @watch ? run_with_watch : run_tests
      end

      # Runs the specs with their output on stderr, and prints what it came to.
      private def run_as_document : Result
        captured = IO::Memory.new
        start_time = Time.instant
        status = Process.run("crystal", test_args + ["--no-color"], env: {"CRYSTAL_ENV" => "test"},
          output: IO::MultiWriter.new(captured, STDERR), error: STDERR)
        code = status.success? ? 0 : (status.exit_code.zero? ? 1 : status.exit_code)
        run = Run.from(captured.to_s, code, (Time.instant - start_time).total_seconds)
        stdout.puts run.to_json
        return success("Tests passed") if code.zero?
        Result.error(run.compiled? ? "Tests failed" : "The specs did not compile", code)
      rescue ex : File::NotFoundError
        Result.error("The crystal compiler is not on PATH")
      end

      # What `crystal` is run with.
      def test_args : Array(String)
        args = ["spec"] + paths
        if filter = @filter
          args << "--example" << filter
        end
        args << "--verbose" if @verbose
        args
      end

      private def run_tests : Result
        Logger.info("Running: crystal #{test_args.join(" ")}")
        start_time = Time.instant

        # The specs run as `test` whatever the shell says: .env.test (loaded at startup for this command) names
        # the test database. The output is the compiler's and the specs' own, as it comes.
        status = Process.run("crystal", test_args, env: {"CRYSTAL_ENV" => "test"}, output: stdout, error: STDERR)
        duration = (Time.instant - start_time).total_seconds

        if status.success?
          success("Tests passed in #{duration.round(2)}s")
        else
          Result.error("Tests failed", status.exit_code.zero? ? 1 : status.exit_code)
        end
      rescue ex : File::NotFoundError
        Result.error("The crystal compiler is not on PATH")
      end

      private def run_with_watch : Result
        Logger.info("Watching for changes; press Ctrl+C to stop")
        run_tests

        file_mtimes = {} of String => Time
        scan_files(file_mtimes)

        loop do
          sleep(0.5.seconds)
          changed_files = detect_changes(file_mtimes)
          next if changed_files.empty?

          Logger.info("Changed: #{changed_files.first}")
          run_tests
        end
      end

      private def scan_files(mtimes : Hash(String, Time))
        patterns = AzuCLI::Config.instance.test_watch_patterns

        patterns.each do |pattern|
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

        patterns = AzuCLI::Config.instance.test_watch_patterns

        patterns.each do |pattern|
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
    end
  end
end
