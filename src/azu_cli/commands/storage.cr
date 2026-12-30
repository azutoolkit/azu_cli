require "json"
require "./base"
require "./verify"
require "../storage/storage"
require "../generators/storage"
require "../utils"

module AzuCLI
  module Commands
    # Adds azu/storage to the project: the migration of its tables, the initializer and the settings.
    class StorageInstall < Base
      @force = false
      @modules = [] of String

      def initialize
        super("storage:install", "Add file storage (azu/storage) to the project: tables, initializer, settings")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("-f", "--force", "Replace the initializer when it exists") { @force = true }
        parser.on("--with MODULES", "Also load #{AzuCLI::Storage::MODULES.keys.join(",")} (comma-separated), and install their programs in the Dockerfile") do |value|
          @modules = value.split(',').map(&.strip).reject(&.empty?).uniq!
          unknown = @modules.find { |name| !AzuCLI::Storage::MODULES.has_key?(name) }
          raise ArgumentError.new("--with takes #{AzuCLI::Storage::MODULES.keys.join(", ")} (got #{unknown || value})") if unknown || @modules.empty?
        end
      end

      def execute : Result
        return usage_error("storage:install takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return Result.error(StorageCommand::NEEDS_AZU) unless AzuCLI::Storage.available?
        unless File.exists?(Utils.schema_file_path)
          return Result.error("#{Utils.schema_file_path} was not found: storage keeps a row for each file, so it needs a web or api project with a database")
        end

        if missing = @modules.find { |name| !AzuCLI::Storage.module?(name) }
          return Result.error("The installed azu has no azu/storage/#{missing}: update azu (`shards update azu`)")
        end

        generator = AzuCLI::Generate::Storage.new(Utils.project_module_name, modules: @modules)
        # With the initializer there, `--with` adds to it.
        add = !@modules.empty? && !@force && File.exists?(AzuCLI::Storage::INITIALIZER)
        files = add ? [] of String : generator.files.keys
        wiring = add ? generator.add_modules(".") : generator.render(".", force: @force)
        (files + wiring.changed).each { |path| stdout.puts "wrote  #{path}" }
        wiring.advice.each { |advice| stdout.puts "to do  #{advice}" }
        stdout.puts "Next: azu db:migrate, then azu generate scaffold Post title:string cover:attachment"
        success
      rescue ex : ArgumentError
        Result.error(ex.message.to_s)
      end

      protected def help_notes : String
        <<-HELP
          Writes a migration for the three azu_storage_* tables and #{AzuCLI::Storage::INITIALIZER}, which serves the
          files below /files, and adds STORAGE_URL and STORAGE_SECRET to .env.example (a random secret goes to the
          git-ignored .env and is not printed). Files are kept in storage/, which git and Docker ignore, and in a
          volume in the project's Dockerfile.

          --with adds resized images (variants), images of PDFs and videos (previews) or sizes and durations (analysis),
          also to an initializer that exists. They run programs: the Dockerfile gets them, on this machine
          azu doctor says what to install. In production STORAGE_URL has to be set: disk:/path, s3:// or gcs://.

          Exit codes: 0 written, 1 it is there already, or the project has no database or an older azu, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu storage:install", "azu storage:install --with variants,previews", "azu generate scaffold Post title:string cover:attachment photos:attachments"]
      end
    end

    # What the commands that ask the app about its files share.
    abstract class StorageCommand < Base
      NEEDS_AZU = "The installed azu cannot keep files for records (#{AzuCLI::Storage::MODULE} is missing): update azu (`shards update azu`)"

      property runner : AzuCLI::Storage::Runner = Verify::DEFAULT_RUNNER

      def native_json? : Bool
        true
      end

      # A result when the command cannot run here.
      protected def refusal : Result?
        return usage_error("#{name} takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return Result.error(NEEDS_AZU) unless AzuCLI::Storage.available?
        return Result.error("#{name} needs azu 1.33.0 or later: update azu (`shards update azu`)") unless AzuCLI::Storage.reports?
        Result.error("This app does not load azu/storage/cql: azu storage:install adds it") unless AzuCLI::Storage.installed?
      end

      protected def ask(request) : JSON::Any
        AzuCLI::Storage.call("./src/#{Utils.project_name}.cr", request, runner)
      end
    end

    # Where the app keeps files, how many there are, and how many no record has.
    class StorageStatus < StorageCommand
      def initialize
        super("storage:status", "Show where uploaded files are kept, how many, and how many no record has")
      end

      def execute : Result
        refusal.try { |result| return result }
        status = ask({action: "status"})["status"]
        if json?
          stdout.puts({v: 1, status: status}.to_json)
        else
          AzuCLI::Storage.lines(status).each { |line| stdout.puts line }
        end
        success
      rescue ex : AzuCLI::Storage::Error
        Result.error(ex.message || "the storage could not be read")
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started) and counts the rows of its database. It does
          not ask the service itself, and prints no name of a file.

          With --json stdout is one document: {v, status: {services: [{name, kind, main, durable}], files, bytes,
          unattached, variants}}, the last one null from an azu that does not count them. A file is unattached when no record
          has it, for example an upload whose form was not sent.

          Exit codes: 0 done, 1 the app does not load azu/storage or could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu storage:status", "azu storage:status --json"]
      end
    end

    # Deletes the files no record has.
    class StoragePurge < StorageCommand
      @older_than = AzuCLI::Storage::OLDER_THAN_HOURS
      @yes = false
      @dry_run = false

      def initialize
        super("storage:purge", "Delete uploaded files that no record has")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--older-than HOURS", "Only files kept longer than this (default: #{AzuCLI::Storage::OLDER_THAN_HOURS})") do |value|
          hours = value.to_i?
          raise ArgumentError.new("--older-than must be a number of hours from 1 to 87600 (got #{value})") unless hours && 1 <= hours <= 87_600
          @older_than = hours
        end
        parser.on("--yes", "Delete without asking") { @yes = true }
        parser.on("--dry-run", "Count the files, delete nothing") { @dry_run = true }
      end

      def execute : Result
        refusal.try { |result| return result }
        confirmation("Delete the files no record has, older than #{@older_than} hours?", @yes || @dry_run, "--yes").try { |result| return result }

        purge = ask({action: "purge", older_than_hours: @older_than, dry_run: @dry_run})["purge"]
        failed = purge["failed"].as_i64
        report(purge)
        return success if failed.zero?
        Result.error("The service did not delete #{AzuCLI::Storage.count(failed)}: the rows are gone, the files stay there. The app's log has the reason")
      rescue ex : AzuCLI::Storage::Error
        Result.error(ex.message || "the files could not be deleted")
      end

      private def report(purge : JSON::Any) : Nil
        if json?
          stdout.puts({v: 1, dry_run: @dry_run, purge: purge}.to_json)
        else
          stdout.puts "#{@dry_run ? "Would delete" : "Deleted"} #{AzuCLI::Storage.count(purge["files"].as_i64)}, #{purge["bytes"].as_i64.humanize_bytes}"
        end
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started) and deletes the files that no record has, from
          the service and the database. If the app keeps files on purpose without attaching them, this deletes those too.
          Without a terminal it needs --yes. In an app with jobs, Azu::Storage::SweepJob does the same on a schedule.

          With --json stdout is one document: {v, dry_run, purge: {files, bytes, failed}}. failed counts files whose
          service refused to delete them.

          Exit codes: 0 done, 1 a file could not be deleted, or the app does not load azu/storage or could not be loaded,
          2 invalid usage or no --yes without a terminal.
          HELP
      end

      def examples : Array(String)
        ["azu storage:purge --dry-run", "azu storage:purge --older-than 168 --yes"]
      end
    end
  end
end
