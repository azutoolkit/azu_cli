require "./base"
require "db"
require "pg"
require "uri"
require "./database/mysql_connection"
require "./database/sql_statements"

module AzuCLI
  module Commands
    # Base class for database commands
    abstract class Database < Base
      # A SQLite URL that names no file (`sqlite3::memory:`, `sqlite3:`): there is nothing to create or drop.
      class InMemoryDatabase < Exception
      end

      property database_url : String?
      property adapter : String = "postgres"
      property database_name : String?
      property host : String = "localhost"
      property port : Int32 = 5432
      property username : String = "postgres"
      property password : String = ""
      property environment : String = "development"
      @sqlite_file : String?
      @url_database_name : String?
      # The options of DATABASE_URL (`sslmode=require`, `ssl-mode=required`), with their `?`
      @url_query : String = ""
      @inferred_database_name = false

      # Connection pool configuration
      property pool_size : Int32 = 10
      property pool_timeout : Int32 = 5
      property checkout_timeout : Int32 = 5

      # Connection health tracking
      property last_connection_check : Time?
      property connection_healthy : Bool = false

      def initialize(name : String = "", description : String = "")
        super(name, description)
        load_database_config
      end

      # Every database command declares its options: an unknown one is a usage error, `--help` never touches
      # the database.

      protected def options(parser : OptionParser) : Nil
        parser.on("-e NAME", "--env NAME", "Environment (default: CRYSTAL_ENV, else development)") { |value| select_environment(value) }
      end

      # `--env` beats AZU_ENV and CRYSTAL_ENV, also for the database name inferred from the project
      # (`<project>_<env>`): `db:drop --env test` never acts on the database of the shell's environment.
      protected def select_environment(name : String) : Nil
        @environment = name
        @environment_given = true
        @database_name = infer_database_name if @inferred_database_name
      end

      @environment_given = false

      # Why a command that destroys data must not run, whatever `--force` says; nil when it may.
      protected def destructive_refusal(task : String) : Result?
        if @environment.strip.downcase == "production" && ENV["CQL_ALLOW_DESTRUCTIVE"]? != "1"
          return error("#{task} is refused in production. To do it anyway, set CQL_ALLOW_DESTRUCTIVE=1 for this one command.")
        end
        shell_database_refusal
      end

      # `--env test` with a DATABASE_URL in the shell acts on the shell's database, not on test's.
      protected def shell_database_refusal : Result?
        return unless @environment_given && overridden_by_shell?

        usage_error("DATABASE_URL in your shell names '#{@database_name}' and wins over the project's .env files, which name another " \
                    "database for '#{@environment}'. Unset it, or leave out --env to use it.")
      end

      # Whether `--env` chose a `.env.<env>` with a database of its own, and a DATABASE_URL of the shell replaced it.
      private def overridden_by_shell? : Bool
        url = ENV["DATABASE_URL"]?.presence
        return false if url.nil? || DotEnv.applied.includes?("DATABASE_URL")
        own = DotEnv.file_value("DATABASE_URL").presence
        !own.nil? && own != url
      end

      # A database name is letters, digits, `_`, `-` and `.`: it becomes a file name for SQLite
      # (`db/<name>.db`), so nothing that could leave that directory.
      protected def select_database(name : String) : Nil
        raise ArgumentError.new("Invalid database name: #{name.inspect}") unless name.matches?(DATABASE_NAME)
        @database_name = name
        @inferred_database_name = false
      end

      protected def positive_integer(value : String, option : String) : Int32
        number = value.to_i?
        raise ArgumentError.new("#{option} needs a positive integer, not '#{value}'") unless number && number > 0
        number
      end

      # Load database configuration from environment or config files
      private def load_database_config
        @environment = ENV["AZU_ENV"]?.presence || ENV["CRYSTAL_ENV"]?.presence || @environment

        # Try DATABASE_URL first
        if url = ENV["DATABASE_URL"]?
          @database_url = url
          parse_database_url(url)
        elsif url = ENV["AZU_DATABASE_URL"]?
          @database_url = url
          parse_database_url(url)
        else
          # Load from individual environment variables
          @host = ENV["AZU_DB_HOST"]? || @host
          @port = ENV["AZU_DB_PORT"]?.try(&.to_i) || @port
          @database_name = ENV["AZU_DB_NAME"]? || ENV["DATABASE_NAME"]? || begin
            @inferred_database_name = true
            infer_database_name
          end
          @username = ENV["AZU_DB_USER"]? || ENV["DATABASE_USER"]? || @username
          @password = ENV["AZU_DB_PASSWORD"]? || ENV["DATABASE_PASSWORD"]? || @password
          @adapter = ENV["AZU_DB_ADAPTER"]? || project_adapter || @adapter
        end

        # Load connection pool configuration
        @pool_size = ENV["AZU_DB_POOL_SIZE"]?.try(&.to_i) || @pool_size
        @pool_timeout = ENV["AZU_DB_POOL_TIMEOUT"]?.try(&.to_i) || @pool_timeout
        @checkout_timeout = ENV["AZU_DB_CHECKOUT_TIMEOUT"]?.try(&.to_i) || @checkout_timeout
      end

      # Parse DATABASE_URL into components
      private def parse_database_url(url : String)
        if url.matches?(/\Asqlite3?:/i)
          @adapter = "sqlite3"
          return remember_sqlite_file(url) # URI.parse rejects `sqlite3://:memory:` and reads the `.` of `./db` as a host
        end

        uri = URI.parse(url)
        @adapter = uri.scheme || "postgres"
        @host = uri.host || "localhost"
        @port = uri.port || default_port_for_adapter
        @username = uri.user || "postgres"
        @password = uri.password || ""
        @database_name = uri.path.try(&.lstrip('/')) || ""
        @url_query = uri.query.presence.try { |query| "?#{query}" } || ""
      end

      # The file a SQLite URL names (`sqlite3://./db/app.db?journal_mode=wal` is `./db/app.db`), and the
      # database name it goes by. The scheme is cut by hand because a SQLite URL is not an authority URL.
      private def remember_sqlite_file(url : String)
        @sqlite_file = url.sub(/\Asqlite3?:(\/\/)?/i, "").split('?', 2).first
        @database_name = @url_database_name = File.basename(@sqlite_file.to_s, ".db")
      end

      # Get default port for database adapter
      private def default_port_for_adapter : Int32
        case @adapter
        when "postgres", "postgresql"
          5432
        when "mysql"
          3306
        when "sqlite", "sqlite3"
          0
        else
          5432
        end
      end

      # Adapter of the project's database driver shard (sqlite3, mysql). PostgreSQL wins when its driver
      # is there, and is what a project without any driver gets.
      private def project_adapter : String?
        dependencies = Utils.project_dependencies
        return if dependencies.includes?("pg")
        {"sqlite3", "mysql"}.find { |driver| dependencies.includes?(driver) }
      end

      # File of a SQLite database. The file of DATABASE_URL belongs to the database that URL names; any
      # other name (`--database other`) is `db/<name>.db`, like the generated project's initializer, so
      # db:drop never deletes the URL's file for another name. SQLite needs no server and creates the
      # file on first use.
      protected def sqlite_path(db_name : String) : String
        file = @sqlite_file
        return "./db/#{db_name}.db" unless file && db_name == @url_database_name
        if file.empty? || file.lstrip('/').starts_with?(":memory:")
          raise InMemoryDatabase.new("#{@database_url} is an in-memory database: it has no file to create, check or drop")
        end
        file
      end

      # The name the generated CQL initializer falls back to: `|| "sqlite3://./db/blog_#{ENV["CRYSTAL_ENV"]? ...`
      INITIALIZER_DATABASE = /ENV\["DATABASE_URL"\]\?\s*\|\|\s*"[^"]*\/([A-Za-z0-9_][A-Za-z0-9_.\-]*)_\#\{ENV\["CRYSTAL_ENV"\]/

      # `<project>_<environment>`, as the app itself names it without a DATABASE_URL: from its initializer, else from
      # shard.yml, else from the current directory.
      private def infer_database_name : String
        Dir.glob("./src/initializers/*.cr").sort.each do |file|
          declared = File.read(file)[INITIALIZER_DATABASE, 1]?
          return "#{declared}_#{@environment}" if declared
        end
        project_name = Utils.has_shard_yml? ? Utils.project_name : Dir.current.split("/").last
        # Sanitize project name to be a valid database identifier:
        # - Replace spaces and hyphens with underscores
        # - Remove any characters that aren't alphanumeric or underscores
        # - Ensure it starts with a letter or underscore
        sanitized_name = project_name
          .gsub(/[\s\-]/, "_")
          .gsub(/[^a-zA-Z0-9_]/, "")
        sanitized_name = "_#{sanitized_name}" if sanitized_name.matches?(/^\d/)
        sanitized_name = "app" if sanitized_name.empty?
        "#{sanitized_name}_#{@environment}"
      end

      # `user:password` for a connection URL. URI.parse hands both back decoded, so they are encoded again:
      # a password with `@`, `/` or `:` would otherwise change the host or the path.
      private def credentials : String
        "#{URI.encode_path_segment(@username)}:#{URI.encode_path_segment(@password)}"
      end

      DATABASE_NAME = /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/

      # Get connection URL for database server (without database name)
      protected def server_connection_url : String
        case @adapter
        when "postgres", "postgresql"
          "postgresql://#{credentials}@#{@host}:#{@port}/postgres#{@url_query}"
        when "mysql"
          "mysql://#{credentials}@#{@host}:#{@port}/mysql#{@url_query}"
        when "sqlite", "sqlite3"
          "sqlite3:#{sqlite_path(@database_name || infer_database_name)}"
        else
          raise "Unsupported database adapter: #{@adapter}"
        end
      end

      # Get connection URL for specific database
      protected def database_connection_url(db_name : String? = nil) : String
        db = db_name || @database_name || infer_database_name

        case @adapter
        when "postgres", "postgresql"
          "postgresql://#{credentials}@#{@host}:#{@port}/#{URI.encode_path_segment(db)}#{@url_query}"
        when "mysql"
          "mysql://#{credentials}@#{@host}:#{@port}/#{URI.encode_path_segment(db)}#{@url_query}"
        when "sqlite", "sqlite3"
          "sqlite3:#{sqlite_path(db)}"
        else
          raise "Unsupported database adapter: #{@adapter}"
        end
      end

      # Connects as the project does.
      private def open_database(url : String, & : ::DB::Database -> T) : T forall T
        ::DB.open(@adapter == "mysql" ? MySQLConnection.url(url) : url) { |db| yield db }
      end

      # Runs a whole SQL script in one transaction where the server allows it, without splitting it: PostgreSQL and
      # SQLite read several statements themselves. MySQL takes them one at a time, on one connection, since a dump sets
      # session variables.
      protected def execute_script(sql : String) : Nil
        case @adapter
        when "sqlite", "sqlite3"
          raise "SQLite refused it (see above)" unless run_sqlite(sql)
        when "mysql"
          open_database(database_connection_url) do |db|
            db.using_connection do |connection|
              SqlStatements.split(sql).each { |statement| MySQLConnection::ScriptStatement.new(connection, statement).run }
            end
          end
        else
          open_database(database_connection_url) do |db|
            db.using_connection { |connection| connection.as(PG::Connection).exec_all(sql) }
          end
        end
      end

      # Execute SQL on database connection
      protected def execute_on_database(sql : String, db_name : String? = nil)
        open_database(database_connection_url(db_name)) do |db|
          db.exec(sql)
        end
      end

      # Query database and return results
      protected def query_database(sql : String, db_name : String? = nil, &)
        open_database(database_connection_url(db_name)) do |db|
          db.query(sql) do |rows|
            yield rows
          end
        end
      end

      # Check database connection health
      protected def check_connection_health : Bool
        checked = @last_connection_check
        return @connection_healthy if checked && (Time.utc - checked).total_seconds < 30

        begin
          if sqlite?
            raise "the SQL above could not run" unless run_sqlite("SELECT 1")
          else
            query_database("SELECT 1") { }
          end
          @connection_healthy = true
          @last_connection_check = Time.utc
          true
        rescue ex
          @connection_healthy = false
          @last_connection_check = Time.utc
          Logger.warn("Database health check failed: #{ex.message}")
          false
        end
      end

      # Validate database connection before operations
      protected def validate_connection : Bool
        unless check_connection_health
          Logger.error("Database connection is not healthy")
          return false
        end
        true
      end

      # Check if database exists
      protected def database_exists?(db_name : String? = nil) : Bool
        db = db_name || @database_name || infer_database_name

        case @adapter
        when "postgres", "postgresql"
          open_database(server_connection_url) do |db_conn|
            db_conn.query_one?(
              "SELECT 1 FROM pg_database WHERE datname = $1",
              db,
              as: Int32
            ) == 1
          end
        when "mysql"
          open_database(server_connection_url) do |db_conn|
            # MySQL returns COUNT(*) as a BIGINT, which crystal-db reads as Int64 (not the Int32 of PostgreSQL)
            db_conn.scalar("SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name = ?", db).as(Int64) > 0
          end
        when "sqlite", "sqlite3"
          File.exists?(sqlite_path(db))
        else
          false
        end
      rescue ex : InMemoryDatabase
        raise ex
      rescue ex : Exception
        Logger.debug("Failed to check database existence: #{ex.message}")
        false
      end

      protected def sqlite? : Bool
        @adapter.in?("sqlite", "sqlite3")
      end

      # An empty file is an empty SQLite database
      protected def create_sqlite_database(db_name : String) : Nil
        path = sqlite_path(db_name)
        Dir.mkdir_p(File.dirname(path))
        File.touch(path)
      end

      # The file and what SQLite keeps beside it (as CQL's own drop does)
      protected def drop_sqlite_database(db_name : String) : Nil
        path = sqlite_path(db_name)
        [path, "#{path}-wal", "#{path}-shm", "#{path}-journal"].each { |file| File.delete?(file) }
      end

      # Get migrations directory
      protected def migrations_dir : String
        "./#{AzuCLI::Config::Paths::MIGRATIONS}"
      end

      # Ensure migrations directory exists
      protected def ensure_migrations_dir
        Dir.mkdir_p(migrations_dir) unless Dir.exists?(migrations_dir)
      end

      # Display database info
      protected def show_database_info
        if rich?
          g = ui.as(UI::Rich).terminal.glyphs
          where = sqlite? ? (sqlite_path(@database_name || infer_database_name) rescue "memory") : "#{@host}:#{@port}"
          ui.note("#{g.pointer} #{@database_name || infer_database_name} #{g.dot} #{@adapter} #{g.dot} #{where} #{g.dot} #{@environment}")
          return
        end
        Logger.info("Database: #{@database_name || infer_database_name}")
        Logger.info("Adapter: #{@adapter}")
        Logger.info("Host: #{@host}:#{@port}")
        Logger.info("Environment: #{@environment}")
      end

      # Get schema file path
      def schema_file_path : String
        "./src/db/schema.cr"
      end

      # Detect schema name from project's schema file
      # Returns tuple of {schema_name, schema_symbol}
      # Examples: "BlogDB" → {"BlogDB", "blog_db"}
      # Uses centralized Utils.detect_schema_info for consistency
      protected def detect_schema_info : {String, String}
        Utils.detect_schema_info
      end
    end
  end
end

require "./database/*"
