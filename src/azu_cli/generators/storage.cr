require "./app_wiring"
require "./migration"
require "../storage/storage"

module AzuCLI
  module Generate
    # `azu storage:install`: files that belong to records (azu's `require "azu/storage/cql"`).
    #
    #   src/db/migrations/<version>_create_azu_storage.cr
    #   src/initializers/storage.cr
    class Storage < AppFiles
      MIGRATION = "create_azu_storage"
      SETTINGS  = <<-ENV
        # Where uploaded files are kept (azu/storage): disk:PATH, s3://bucket?region=eu-west-1 or gcs://bucket. Without it, the
        # directory storage/. Production does not boot without it.
        # STORAGE_URL=disk:storage
        # Signs the addresses of files. Required in production. Generate with: openssl rand -hex 32
        STORAGE_SECRET=

        ENV
      CQL_REQUIRE      = /^require "azu\/storage\/cql"$/m
      RUNTIME_PACKAGES = /apt-get install -y --no-install-recommends ca-certificates(?: [a-z0-9.+-]+)*/
      VOLUME           = "ENV STORAGE_URL=disk:/data/storage"

      def initialize(app_module : String, @schema : String = Utils.schema_name, @root : String = ".", @modules : Array(String) = [] of String)
        super(app_module)
      end

      # For a project that has the initializer: loads the modules in it, and has the Dockerfile install their programs.
      def add_modules(root : String) : AppWiring
        AppWiring.new(root).tap do |wiring|
          load_modules(wiring)
          docker_programs(wiring)
        end
      end

      getter files : Hash(String, String) do
        files = {AzuCLI::Storage::INITIALIZER => initializer_source}
        if Dir.glob(File.join(@root, Migration::OUTPUT_DIR, "*_#{MIGRATION}.cr")).empty?
          version = Migration.next_version
          files["#{Migration::OUTPUT_DIR.lchop("./")}/#{version}_#{MIGRATION}.cr"] = migration_source(version)
        end
        files
      end

      protected def wire(wiring : AppWiring) : Nil
        wiring.document_setting("STORAGE_URL", SETTINGS)
        wiring.secret("STORAGE_SECRET")
        ignore(wiring, ".gitignore", "/storage/")
        ignore(wiring, ".dockerignore", "storage")
        docker_volume(wiring)
        return if @modules.empty?
        load_modules(wiring)
        docker_programs(wiring)
      end

      private def load_modules(wiring : AppWiring) : Nil
        lines = @modules.map { |name| %(require "azu/storage/#{name}") }
        wiring.edit(AzuCLI::Storage::INITIALIZER, "Add after `require \"azu/storage/cql\"`: #{lines.join("; ")}") do |source|
          missing = lines.reject { |line| source.lines.any? { |existing| existing.strip == line } }
          next source if missing.empty?
          source.sub(CQL_REQUIRE) { |line| "#{line}\n#{missing.join('\n')}" } if source.matches?(CQL_REQUIRE)
        end
      end

      # Into the `apt-get install` of the runtime stage, which `azu new` starts with ca-certificates.
      private def docker_programs(wiring : AppWiring) : Nil
        return unless File.exists?(File.join(wiring.root, "Dockerfile"))
        packages = AzuCLI::Storage.packages(@modules)
        wiring.edit("Dockerfile", "Install in the image that runs the app: #{packages.join(" ")}") do |source|
          line = source[RUNTIME_PACKAGES]? || next
          missing = packages - line.split
          source.sub(line, ([line] + missing).join(' '))
        end
      end

      private def ignore(wiring : AppWiring, path : String, line : String) : Nil
        return unless File.exists?(File.join(wiring.root, path))
        wiring.edit(path, "") do |source|
          source.lines.any? { |existing| existing.strip == line } ? source : "#{source.rstrip}\n#{line}\n"
        end
      end

      # A container's own disk goes with the container: the files go to the volume `/data`, which a SQLite project has.
      private def docker_volume(wiring : AppWiring) : Nil
        return unless File.exists?(File.join(wiring.root, "Dockerfile"))
        wiring.edit("Dockerfile", "Give the container a volume for uploaded files, and set STORAGE_URL=disk:/path/on/it, or use s3:// or gcs://") do |source|
          next source if source.includes?("STORAGE_URL")
          if source.matches?(/^VOLUME \/data$/m)
            source.sub(/^VOLUME \/data$/m, "VOLUME /data\n# Uploaded files. With several containers use s3:// or gcs:// instead (src/initializers/storage.cr).\n#{VOLUME}")
          elsif source.matches?(/^USER app$/m)
            source.sub(/^USER app$/m, <<-DOCKER)
              # Uploaded files live on a volume, which outlives the container. With several containers use s3:// or gcs:// instead
              # (src/initializers/storage.cr). A bind mount keeps the host directory's owner, so `chown 10001` it.
              RUN mkdir /data && chown app /data
              VOLUME /data
              #{VOLUME}
              USER app
              DOCKER
          end
        end
      end

      def initializer_source : String
        <<-CRYSTAL
          # Files people upload, kept for records (azu/storage). STORAGE_URL says where, from the environment or `.env`:
          # disk:PATH, s3://bucket?region=eu-west-1 or gcs://bucket. Without it they go to the directory storage/, and in
          # specs to memory. In production the app does not boot without STORAGE_URL and STORAGE_SECRET.
          # See docs/how-to/file-handling/attach-files.md in azu.
          require "azu/storage/cql"
          # require "azu/storage/s3"  # Amazon S3, Cloudflare R2, MinIO: also AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY
          # require "azu/storage/gcs" # Google Cloud Storage: also GOOGLE_APPLICATION_CREDENTIALS

          # The schema that has the azu_storage_* tables.
          Azu::Storage.bind(#{@schema})

          # Serves the files below /files. Each address is signed, and who has one can read the file without signing in: check
          # the person where you hand it out, and give a private file a short life (`redirect_path(expires_in: 10.minutes)`).
          Azu::App.default.routes { mount Azu::Storage.app, at: "/files" }

          CRYSTAL
      end

      # The migration of azu's docs/reference/api/storage-records.md.
      def migration_source(version : String) : String
        <<-CRYSTAL
          # The tables of azu/storage: a row for each file, and which record has it.
          class CreateAzuStorage < CQL::Migration(#{version}_i64)
            def change
              create_table :azu_storage_blobs do
                primary :id, Int64, auto_increment: true
                varchar :key, size: 64
                varchar :filename, size: 255
                varchar :content_type, size: 255
                json :metadata
                varchar :service_name, size: 64
                bigint :byte_size
                varchar :checksum, size: 64
                timestamp :created_at
                index :key, unique: true
              end

              create_table :azu_storage_attachments do
                primary :id, Int64, auto_increment: true
                varchar :name, size: 64
                varchar :record_type, size: 255
                varchar :record_id, size: 64
                bigint :blob_id
                timestamp :created_at
                foreign_key :blob_id, references: :azu_storage_blobs
                index [:record_type, :record_id, :name, :blob_id], unique: true, name: "idx_azu_storage_attachments_uniqueness"
                index :blob_id
              end

              # For resized copies of images.
              create_table :azu_storage_variant_records do
                primary :id, Int64, auto_increment: true
                bigint :blob_id
                varchar :variation_digest, size: 64
                foreign_key :blob_id, references: :azu_storage_blobs
                index [:blob_id, :variation_digest], unique: true, name: "idx_azu_storage_variant_records_uniqueness"
              end
            end
          end

          CRYSTAL
      end
    end
  end
end
