require "../database"

module AzuCLI
  module Commands
    module DB
      # Drop database command
      class Drop < Database
        property force : Bool = false

        def initialize
          super("db:drop", "Drop the database for the current environment")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          # Before the server is asked anything: without a terminal and without --force this is a usage error,
          # whether or not the database (or its server) is there.
          if refusal = confirmation("Drop database '#{db_name}'?", @force)
            return refusal
          end

          unless database_exists?(db_name)
            return error("Database '#{db_name}' does not exist")
          end

          Logger.info("Dropping database '#{db_name}'...")
          drop_database(db_name)
          Logger.info("✓ Database '#{db_name}' dropped successfully")

          success("Database dropped")
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-f", "--force", "Do not ask for confirmation") { @force = true }
          parser.on("-y", "--yes", "Same as --force") { @force = true }
          parser.on("-d NAME", "--database NAME", "Database name (default: from DATABASE_URL, else <project>_<env>)") { |value| select_database(value) }
        end

        private def drop_database(db_name : String)
          case @adapter
          when "postgres", "postgresql"
            # Terminate existing connections
            execute_on_server(
              "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = $1 AND pid <> pg_backend_pid()", db_name)
            execute_on_server("DROP DATABASE #{quoted_database(db_name)}")
          when "mysql"
            execute_on_server("DROP DATABASE #{quoted_database(db_name)}")
          when "sqlite", "sqlite3"
            File.delete(sqlite_path(db_name)) if File.exists?(sqlite_path(db_name))
          else
            raise "Unsupported adapter: #{@adapter}"
          end
        rescue ex
          raise "Failed to drop database: #{ex.message}"
        end
      end
    end
  end
end
