require "json"
require "../scratch_file"

module AzuCLI
  # Uploaded files (azu/storage): `azu storage:status` and `storage:purge` compile and load the application (its server is
  # not started) with a small script that asks azu, and writes one JSON document. No name or key of a file is in it.
  module Storage
    # The file an azu that keeps files for records installs.
    MODULE = "lib/azu/src/azu/storage/cql.cr"
    # Where azu says how many files are kept (azu 1.33.0): status and purge ask it.
    REPORTS     = "lib/azu/src/azu/instrumentation.cr"
    INITIALIZER = "src/initializers/storage.cr"
    # The providers whose service the app requires itself (`require "azu/storage/s3"`).
    PROVIDERS = %w[s3 gcs]
    # As azu's `SweepJob`: a younger upload may belong to a form that is not sent yet.
    OLDER_THAN_HOURS = 48
    # The variable with the request, and the one naming the file the script writes its answer to.
    REQUEST = "AZU_STORAGE_REQUEST"
    OUTPUT  = "AZU_STORAGE_OUTPUT"

    # A program that reads uploaded files. One of *commands* (with the argument that prints its version) is enough.
    record Program, purpose : String, commands : Array({String, String}), package : String

    IMAGES = Program.new("images", [{"vips", "--version"}, {"magick", "-version"}, {"convert", "-version"}], "libvips-tools")

    # What the opt-in modules `azu/storage/<name>` need installed where the app runs.
    MODULES = {
      "variants" => [IMAGES],
      "previews" => [IMAGES, Program.new("images of PDFs", [{"pdftoppm", "-v"}], "poppler-utils"), Program.new("images of videos", [{"ffmpeg", "-version"}], "ffmpeg")],
      "analysis" => [IMAGES, Program.new("pages of PDFs", [{"pdfinfo", "-v"}], "poppler-utils"), Program.new("size and duration of videos and sounds", [{"ffprobe", "-version"}], "ffmpeg")],
    }

    # The Debian packages with the programs of *modules*.
    def self.packages(modules : Enumerable(String)) : Array(String)
      modules.flat_map { |name| MODULES[name].map(&.package) }.uniq!
    end

    # Whether the installed azu has the module.
    def self.module?(name : String, dir : String = ".") : Bool
      File.exists?(File.join(dir, "lib/azu/src/azu/storage/#{name}.cr"))
    end

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    # Whether the installed azu has it.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # Whether it can say how many files there are.
    def self.reports?(dir : String = ".") : Bool
      path = File.join(dir, REPORTS)
      available?(dir) && File.exists?(path) && File.read(path).includes?("storage_kept")
    end

    # Whether the app loads it.
    def self.installed?(dir : String = ".") : Bool
      Dir.glob(File.join(dir, "src", "**", "*.cr")).any? { |file| File.read(file).matches?(/^\s*require "azu\/storage\/cql"/m) }
    end

    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/storage/cql"

        def __azu_storage_services
          (Azu::Instrumentation.storage_services.try(&.call(Azu::CONFIG)) || [] of Azu::Instrumentation::StorageService).map do |service|
            {name: service.name, kind: service.kind, main: service.main, durable: service.durable}
          end
        end

        # How many of the files are resized copies; nil from an azu that does not count them.
        def __azu_storage_variants(kept)
          kept.responds_to?(:variants) ? kept.variants : nil
        end

        # Counts what it deletes, or with *dry_run* would delete. A file its service refused to delete is counted apart:
        # its row is gone by then.
        def __azu_storage_purge(older_than : Time::Span, dry_run : Bool)
          files = bytes = failed = 0_i64
          Azu::Instrumentation.on_storage { |event| failed += 1 if event.operation == "delete" && event.error }
          Azu::Storage::Blob.each_unattached(older_than) do |blob|
            next unless dry_run || blob.purge
            files += 1
            bytes += blob.byte_size
          end
          {files: files, bytes: bytes, failed: failed}
        end

        def __azu_storage_answer(request : JSON::Any) : String
          if request["action"].as_s == "purge"
            purged = __azu_storage_purge(request["older_than_hours"].as_i.hours, request["dry_run"].as_bool)
            return {ok: true, purge: purged}.to_json
          end
          kept = Azu::Storage::Blob.kept
          {ok: true, status: {services: __azu_storage_services, files: kept.files, bytes: kept.bytes, unattached: kept.unattached, variants: __azu_storage_variants(kept)}}.to_json
        rescue ex
          {ok: false, error: "\#{ex.class}: \#{ex.message}"}.to_json
        end

        File.write(ENV["#{OUTPUT}"], __azu_storage_answer(JSON.parse(ENV["#{REQUEST}"])))
        CRYSTAL
    end

    # Runs the script from the project directory with *request* and gives its answer.
    def self.call(app_file : String, request, runner : Runner, dir : String = Dir.current) : JSON::Any
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      ScratchFile.with("tmp_storage_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {REQUEST => request.to_json, OUTPUT => report} of String => String?)
          unless code.zero? && File.exists?(report)
            raise Error.new("the application could not be loaded to ask its storage:\n#{output.lines.last(20).join('\n')}")
          end
          answer(File.read(report))
        ensure
          File.delete?(report)
        end
      end
    end

    def self.answer(content : String) : JSON::Any
      document = JSON.parse(content)
      return document if document["ok"]?.try(&.as_bool?)
      message = document["error"]?.try(&.as_s?) || "storage did not answer"
      message += ". Are its tables there? Run azu db:migrate" if message.includes?("azu_storage_")
      raise Error.new(message)
    rescue ex : JSON::ParseException
      raise Error.new("the application's answer is not valid JSON: #{ex.message}")
    end

    # The status as a person reads it.
    def self.lines(status : JSON::Any) : Array(String)
      lines = status["services"].as_a.map do |service|
        notes = [service["main"].as_bool ? "new files go here" : "older files", service["durable"].as_bool ? nil : "lost when the app stops"].compact
        "#{service["name"].as_s}  #{service["kind"].as_s.lchop("Service::")}  (#{notes.join(", ")})"
      end
      variants = status["variants"]?.try(&.as_i64?).try { |number| ", #{number} of them variants" unless number.zero? }
      lines << "#{count(status["files"].as_i64)}, #{status["bytes"].as_i64.humanize_bytes}#{variants}; #{status["unattached"].as_i64} not attached to a record"
    end

    def self.count(files : Int64) : String
      "#{files} file#{"s" unless files == 1}"
    end
  end
end
