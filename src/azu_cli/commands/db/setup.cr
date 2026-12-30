require "../database"
require "./create"
require "./migrate"
require "./seed"

module AzuCLI
  module Commands
    module DB
      # Setup database (create and migrate)
      class Setup < Database
        property with_seed : Bool = false

        def initialize
          super("db:setup", "setup database (create, migrate, seed)")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          Logger.info("Setting up database '#{db_name}'...")
          show_database_info

          # Create database if it doesn't exist
          if database_exists?(db_name)
            Logger.info("Database already exists")
          else
            Logger.info("Creating database...")
            create_cmd = Create.new
            create_cmd.database_name = @database_name
            create_cmd.environment = @environment
            create_cmd.ui = ui
            result = create_cmd.execute
            return result unless result.success?
          end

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
            return error("The database was set up and migrated, but not seeded. #{result.error || result.message}") unless result.success?
          end

          Logger.info("✓ Database setup completed successfully")
          success("Database setup completed")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("--seed", "Seed after migrating") { @with_seed = true }
          parser.on("--no-seed", "Do not seed (default)") { @with_seed = false }
        end
      end
    end
  end
end
