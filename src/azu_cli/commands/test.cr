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

      def declares_options? : Bool
        true
      end

      def supports_json? : Bool
        false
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
        @watch ? run_with_watch : run_tests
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
