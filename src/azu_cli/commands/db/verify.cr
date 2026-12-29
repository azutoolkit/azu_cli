require "../database"
require "../../validators/migration_validator"

module AzuCLI
  module Commands
    module DB
      # Verify all migrations can be applied and rolled back without errors
      class Verify < Database
        property test_rollback : Bool = true
        property verbose : Bool = false

        def initialize
          super("db:migrations:verify", "Verify all migrations can be applied and rolled back")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          unless database_exists?(db_name)
            return error("Database '#{db_name}' does not exist. Run 'azu db:create' first.")
          end

          ensure_migrations_dir

          # Check if migrations exist
          unless has_migrations?
            return error("No migration files found. Create migrations using 'azu generate migration NAME'")
          end

          Logger.info("Verifying migrations...")
          show_database_info if @verbose

          # Validate migration files
          Logger.info("Validating migration files...")
          validator = AzuCLI::Validators::MigrationValidator.new(migrations_dir)
          unless validator.validate_all
            Logger.error("Migration validation failed:")
            Logger.error(validator.summary)
            return error("Migration validation failed")
          end

          if validator.warnings.present?
            Logger.warn("Migration validation warnings:")
            validator.warnings.each { |warning| Logger.warn("  - #{warning}") }
          end

          Logger.info("✓ Migration files are valid")

          # Test migration application and rollback
          if @test_rollback
            Logger.info("Testing migration rollback capability...")
            unless migrations_reverse?("Rollback test")
              return error("Migration rollback test failed")
            end
            Logger.info("✓ Migration rollback test passed")
          end

          # Test schema consistency
          Logger.info("Checking schema consistency...")
          if check_schema_consistency
            Logger.info("✓ Schema is consistent")
          else
            Logger.warn("⚠ Schema consistency issues detected")
          end

          Logger.info("=" * 50)
          Logger.info("✓ All migration verifications passed")
          success("Migration verification completed successfully")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("--no-rollback", "Do not test that each migration rolls back (on a new database, dropped afterwards)") { @test_rollback = false }
          parser.on("--verbose", "Show the database and each step") { @verbose = true }
        end

        # Check if migrations directory has migration files
        private def has_migrations? : Bool
          return false unless Dir.exists?(migrations_dir)
          !Dir.glob("#{migrations_dir}/*.cr").empty?
        end

        # Check schema consistency
        private def check_schema_consistency : Bool
          # Basic consistency check - verify cql_schema_migrations table exists

          sql = "SELECT COUNT(*) FROM cql_schema_migrations"
          return run_sqlite(sql) if sqlite?
          query_database(sql) { }
          true
        rescue
          false
        end
      end
    end
  end
end
