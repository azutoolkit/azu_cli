require "../database"

module AzuCLI
  module Commands
    module DB
      # Create database command
      class Create < Database
        property force : Bool = false

        def initialize
          super("db:create", "Create the database for the current environment")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          if database_exists?(db_name)
            if @force
              if refusal = destructive_refusal("Dropping a database")
                return refusal
              end
              Logger.warn("Database '#{db_name}' already exists. Dropping...")
              drop_database(db_name)
            else
              return error("Database '#{db_name}' already exists. Use --force to recreate.")
            end
          end

          Logger.info("Creating database '#{db_name}'...")
          create_database(db_name)
          Logger.info("✓ Database '#{db_name}' created successfully")

          success("Database created")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-f", "--force", "Drop and create again when the database exists") { @force = true }
          parser.on("-y", "--yes", "Same as --force") { @force = true }
          parser.on("-d NAME", "--database NAME", "Database name (default: from DATABASE_URL, else <project>_<env>)") { |value| select_database(value) }
        end
      end
    end
  end
end
