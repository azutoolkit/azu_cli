require "../database"
require "../../validators/migration_validator"

module AzuCLI
  module Commands
    module DB
      # Rollback database migrations using CQL's Migrator
      class Rollback < Database
        property steps : Int32 = 1
        property version : Int64?
        property verbose : Bool = false
        property dry_run : Bool = false
        property force : Bool = false

        def initialize
          super("db:rollback", "Rollback the last migration(s)")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          if refusal = shell_database_refusal
            return refusal
          end

          unless database_exists?(db_name)
            return error("Database '#{db_name}' does not exist")
          end

          ensure_migrations_dir

          # Check if migrations exist
          unless has_migrations?
            return error("No migration files found")
          end

          # Validate migrations
          validator = AzuCLI::Validators::MigrationValidator.new(migrations_dir)
          unless validator.validate_all
            Logger.error("Migration validation failed:")
            Logger.error(validator.summary)
            return error("Migration validation failed: fix the migration files listed above.")
          end

          # Get applied migrations
          applied_versions = applied_migration_versions
          if applied_versions.empty?
            Logger.info("No applied migrations to rollback")
            return success("No migrations to rollback")
          end

          if to_roll_back(applied_versions).empty?
            Logger.info("No migration newer than #{@version} is applied")
            return success("No migrations to rollback")
          end

          # Handle dry-run mode
          if @dry_run
            return execute_dry_run(applied_versions)
          end

          # Show data loss warnings
          if refusal = confirm_rollback(applied_versions)
            return refusal
          end

          # Create a temporary migration runner script
          runner_script = create_migration_runner_script("down", version, steps)

          Logger.info("Rolling back #{to_roll_back(applied_versions).size} migration(s)...") unless rich?
          show_database_info if @verbose

          # Execute the runner script
          result = execute_runner_script(runner_script)

          # Clean up the temporary script
          File.delete(runner_script) if File.exists?(runner_script)

          if result
            Logger.info("✓ Rollback completed successfully") unless rich?
            success("Rollback completed")
          else
            error("Rollback failed")
          end
        rescue ex : Exception
          error("Rollback failed: #{ex.message}")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-s N", "--steps N", "Roll back N migrations (default: 1)") { |value| @steps = positive_integer(value, "--steps") }
          parser.on("-v VERSION", "--version VERSION", "Roll back to this version, which stays applied") { |value| @version = value.to_i64? || raise ArgumentError.new("Invalid version: #{value}") }
          parser.on("--verbose", "Show the database and each step") { @verbose = true }
          parser.on("--dry-run", "Show what would run; change nothing") { @dry_run = true }
          parser.on("-f", "--force", "Do not ask for confirmation") { @force = true }
          parser.on("-y", "--yes", "Same as --force") { @force = true }
        end

        # Check if migrations directory has migration files
        private def has_migrations? : Bool
          return false unless Dir.exists?(migrations_dir)
          !Dir.glob("#{migrations_dir}/*.cr").empty?
        end

        # Create a temporary migration runner script
        private def create_migration_runner_script(action : String, version : Int64? = nil, steps : Int32? = nil) : String
          scratch_prefix = ".azu_rollback_"

          script_content = String.build do |io|
            io << migrator_script_header(regenerate_schema: true, data_migrations: true)

            case action
            when "up"
              if ver = version
                io << "migrator.up_to(#{ver}_i64)\n"
              elsif st = steps
                io << "migrator.up(#{st})\n"
              else
                io << "migrator.up\n"
              end
            when "down"
              if ver = version
                io << "migrator.down_to(#{ver}_i64)\n"
              elsif st = steps
                io << "migrator.rollback(#{st})\n"
              else
                io << "migrator.rollback(#{st || 1})\n"
              end
            when "redo"
              io << "migrator.redo\n"
            end
          end

          ScratchFile.create(scratch_prefix, script_content, Dir.current)
        end

        # Execute the migration runner script
        private def execute_runner_script(script_path : String) : Bool
          ScratchFile.guard(script_path) { run_crystal_script(script_path, "Rollback") }
        end

        # The applied versions this run takes back: those above `--version`, which itself stays, or the last `--steps`.
        def to_roll_back(applied_versions : Array(Int64)) : Array(Int64)
          target = @version
          target ? applied_versions.select { |version| version > target } : applied_versions.last(@steps)
        end

        # Execute dry-run mode
        private def execute_dry_run(applied_versions : Array(Int64)) : Result
          Logger.info("DRY RUN MODE - No changes will be made")
          Logger.info("=" * 50)

          # Determine which migrations will be rolled back
          migrations_to_rollback = to_roll_back(applied_versions)

          Logger.info("Migrations that would be rolled back:")
          migrations_to_rollback.each do |version|
            Logger.info("  #{version}")
          end

          Logger.info("=" * 50)
          Logger.info("To perform this rollback, run without --dry-run")

          success("Dry run completed")
        end

        # Lists what would be rolled back and asks (not with --force). nil to go on.
        private def confirm_rollback(applied_versions : Array(Int64)) : Result?
          return if @force

          migrations_to_rollback = to_roll_back(applied_versions)
          Logger.warn("Rolling back may lose data. Migrations to roll back: #{migrations_to_rollback.join(", ")}")
          confirmation("Roll back #{migrations_to_rollback.size} migration(s)?", false)
        end

        # Public test helper to access private method for testing
        def test_create_migration_runner_script(action : String, version : Int64? = nil, steps : Int32? = nil) : String
          create_migration_runner_script(action, version, steps)
        end
      end
    end
  end
end
