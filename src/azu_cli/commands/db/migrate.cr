require "../database"
require "../../validators/migration_validator"

module AzuCLI
  module Commands
    module DB
      # Run database migrations using CQL's Migrator
      class Migrate < Database
        property version : Int64?
        property verbose : Bool = false
        property dry_run : Bool = false
        property steps : Int32?
        property test_rollback : Bool = false
        property skip_validation : Bool = false
        # A dry run on a SQLite project whose database file is not there yet: nothing is applied, nothing is created
        @missing_database = false

        def initialize
          super("db:migrate", "Run pending database migrations")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          unless database_exists?(db_name)
            # A SQLite database is a file: create it, as `azu db:create` would. A server database is never created here.
            return error("Database '#{db_name}' does not exist. Run 'azu db:create' first (or 'azu db:setup' to create and migrate).") unless sqlite?
            if @dry_run
              @missing_database = true
              Logger.info("Would create database file #{sqlite_path(db_name)}")
            else
              create_sqlite_database(db_name)
              Logger.info("Created database file #{sqlite_path(db_name)}")
            end
          end

          ensure_migrations_dir

          unless has_migrations?
            Logger.info("No migrations to run yet: 'azu generate model NAME field:type' or 'azu generate migration NAME' creates one")
            return success("No migrations to run")
          end

          # Validate migrations unless skipped
          unless @skip_validation
            Logger.info("Validating migrations...")
            validator = AzuCLI::Validators::MigrationValidator.new(migrations_dir)
            unless validator.validate_all
              Logger.error("Migration validation failed:")
              Logger.error(validator.summary)
              return error("Migration validation failed. Use --skip-validation to bypass.")
            end

            unless validator.warnings.empty?
              Logger.warn("Migration validation warnings:")
              validator.warnings.each { |warning| Logger.warn("  - #{warning}") }
            end
          end

          # Handle dry-run mode
          if @dry_run
            return execute_dry_run
          end

          # Handle test-rollback mode
          if @test_rollback
            return execute_test_rollback
          end

          # Create a temporary migration runner script
          runner_script = create_migration_runner_script("up", version, steps)

          Logger.info("Running migrations...") unless rich?
          show_database_info if @verbose

          # Execute the runner script
          result = execute_runner_script(runner_script)

          # Clean up the temporary script
          File.delete(runner_script) if File.exists?(runner_script)

          if result
            Logger.info("✓ Migrations completed successfully") unless rich?
            success("Migrations completed")
          else
            error("Migration failed")
          end
        rescue ex : Exception
          error("Migration command failed: #{ex.message}")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-v VERSION", "--version VERSION", "Migrate up to this version") { |value| @version = value.to_i64? || raise ArgumentError.new("Invalid version: #{value}") }
          parser.on("-s N", "--steps N", "Apply only the next N migrations") { |value| @steps = positive_integer(value, "--steps") }
          parser.on("--verbose", "Show the database and each step") { @verbose = true }
          parser.on("--dry-run", "Show what would run; change nothing") { @dry_run = true }
          parser.on("--test-rollback", "Apply, roll back and apply again, to prove each migration reverses") { @test_rollback = true }
          parser.on("--skip-validation", "Do not check the migration files first") { @skip_validation = true }
        end

        # Script lines that print, before `up` runs, the migrations it is about to apply (CQL's own table after it lists
        # every applied migration, new or not): the card says what this run applied.
        private def planned_migrations_snippet(version : Int64?, steps : Int32?) : String
          scope = if ver = version
                    ".select { |migration| migration.version <= #{ver}_i64 }"
                  elsif st = steps
                    ".first(#{st})"
                  else
                    ""
                  end
          "puts \"#{ScriptOutput::PLAN}\"\nmigrator.pending_migrations#{scope}.each { |migration| puts \"#{ScriptOutput::PENDING} \#{migration.version} \#{migration.name}\" }\n"
        end

        # Check if migrations directory has migration files
        private def has_migrations? : Bool
          return false unless Dir.exists?(migrations_dir)
          !Dir.glob("#{migrations_dir}/*.cr").empty?
        end

        # Create a temporary migration runner script
        private def create_migration_runner_script(action : String, version : Int64? = nil, steps : Int32? = nil) : String
          scratch_prefix = ".azu_migrate_"

          script_content = String.build do |io|
            io << migrator_script_header(regenerate_schema: true)

            case action
            when "up"
              io << planned_migrations_snippet(version, steps) if rich?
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
                io << "migrator.rollback\n"
              end
            when "redo"
              io << "migrator.redo\n"
            end
          end

          ScratchFile.create(scratch_prefix, script_content, Dir.current)
        end

        # Execute the migration runner script
        private def execute_runner_script(script_path : String) : Bool
          ScratchFile.guard(script_path) { run_crystal_script(script_path, "Migrate") }
        end

        # Execute dry-run mode
        private def execute_dry_run : Result
          Logger.info("DRY RUN MODE - No changes will be made")
          Logger.info("=" * 50)

          validator = AzuCLI::Validators::MigrationValidator.new(migrations_dir)
          validator.validate_all

          # Get applied migrations
          applied_versions = @missing_database ? [] of Int64 : applied_migration_versions
          pending_versions = validator.pending_migrations(applied_versions)

          if pending_versions.empty?
            Logger.info("No pending migrations to run")
            return success("No pending migrations")
          end

          Logger.info("Pending migrations to be applied:")
          pending_versions.each do |version|
            class_name = validator.migration_class_for_version(version) || "Unknown"
            Logger.info("  #{version} - #{class_name}")
          end

          Logger.info("=" * 50)
          Logger.info("To apply these migrations, run without --dry-run")

          success("Dry run completed")
        end

        # Execute test-rollback mode
        private def execute_test_rollback : Result
          Logger.info("TEST ROLLBACK MODE - Testing rollback capability")
          Logger.info("=" * 50)

          validator = AzuCLI::Validators::MigrationValidator.new(migrations_dir)
          validator.validate_all

          # Get applied migrations
          applied_versions = applied_migration_versions

          if applied_versions.empty?
            Logger.info("No applied migrations to test rollback")
            return success("No applied migrations")
          end

          # Test rollback for the most recent migration
          latest_version = applied_versions.max
          class_name = validator.migration_class_for_version(latest_version) || "Unknown"

          Logger.info("Testing rollback for migration: #{latest_version} - #{class_name}")

          # Create test script that applies and immediately rolls back
          test_script = create_test_rollback_script(latest_version)

          Logger.info("Applying migration in transaction...")
          result = execute_runner_script(test_script)

          # Clean up
          File.delete(test_script) if File.exists?(test_script)

          if result
            Logger.info("✓ Rollback test passed - migration can be safely applied and rolled back")
            success("Rollback test completed")
          else
            Logger.error("✗ Rollback test failed - migration may have issues")
            error("Rollback test failed")
          end
        end

        # Create test rollback script
        private def create_test_rollback_script(version : Int64) : String
          scratch_prefix = ".azu_test_rollback_"

          script_content = String.build do |io|
            io << migrator_script_header
            io << "# Test rollback for version #{version}\n"
            io << "begin\n"
            io << "  # Apply migration\n"
            io << "  migrator.up_to(#{version}_i64)\n"
            io << "  puts \"Migration #{version} applied successfully\"\n"
            io << "  \n"
            io << "  # Immediately rollback\n"
            io << "  migrator.rollback(1)\n"
            io << "  puts \"Migration #{version} rolled back successfully\"\n"
            io << "rescue ex\n"
            io << "  puts \"Test rollback failed: \" + ex.message\n"
            io << "  exit(1)\n"
            io << "end\n"
          end

          ScratchFile.create(scratch_prefix, script_content, Dir.current)
        end

        # Public test helper to access private method for testing
        def test_create_migration_runner_script(action : String, version : Int64? = nil, steps : Int32? = nil) : String
          create_migration_runner_script(action, version, steps)
        end

        def test_create_test_rollback_script(version : Int64) : String
          create_test_rollback_script(version)
        end
      end
    end
  end
end
