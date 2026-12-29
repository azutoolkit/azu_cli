require "../database"
require "./drop"
require "./create"
require "./migrate"
require "./seed"

module AzuCLI
  module Commands
    module DB
      # Reset database (drop, create, migrate, seed)
      class Reset < Database
        property force : Bool = false
        property with_seed : Bool = true

        def initialize
          super("db:reset", "reset database (drop, create, migrate)")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          if refusal = destructive_refusal("Resetting a database")
            return refusal
          end

          if refusal = confirmation("Reset database '#{db_name}'? All data will be lost.", @force)
            return refusal
          end

          Logger.info("Resetting database '#{db_name}'...")
          show_database_info

          # Drop database if it exists
          if database_exists?(db_name)
            Logger.info("Dropping database...")
            drop_cmd = Drop.new
            drop_cmd.force = true
            drop_cmd.database_name = @database_name
            drop_cmd.environment = @environment
            drop_cmd.ui = ui
            result = drop_cmd.execute
            return result unless result.success?
          end

          # Create database
          Logger.info("Creating database...")
          create_cmd = Create.new
          create_cmd.database_name = @database_name
          create_cmd.environment = @environment
          create_cmd.ui = ui
          result = create_cmd.execute
          return result unless result.success?

          # Run migrations (schema file will be automatically updated by CQL Migrator)
          Logger.info("Running migrations...")
          migrate_cmd = Migrate.new
          migrate_cmd.database_name = @database_name
          migrate_cmd.environment = @environment
          migrate_cmd.ui = ui
          result = migrate_cmd.execute
          return result unless result.success?

          # Seed database if requested
          if @with_seed && !Seeds.new(@environment).entries.empty?
            Logger.info("Seeding database...")
            seed_cmd = Seed.new
            seed_cmd.database_name = @database_name
            seed_cmd.environment = @environment
            seed_cmd.ui = ui
            result = seed_cmd.execute
            return error("The database was reset and migrated, but not seeded. #{result.error || result.message}") unless result.success?
          end

          Logger.info("✓ Database reset completed successfully")
          success("Database reset completed")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-f", "--force", "Do not ask for confirmation") { @force = true }
          parser.on("-y", "--yes", "Same as --force") { @force = true }
          parser.on("--seed", "Seed after migrating (default)") { @with_seed = true }
          parser.on("--no-seed", "Do not seed") { @with_seed = false }
        end
      end
    end
  end
end
