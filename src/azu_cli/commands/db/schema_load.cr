require "../database"

module AzuCLI
  module Commands
    module DB
      # Load schema from file (fast alternative to running migrations)
      class SchemaLoad < Database
        property schema_file : String?
        property force : Bool = false
        property yes : Bool = false

        def initialize
          super("db:schema:load", "Load schema from file")
        end

        def execute : Result
          db_name = @database_name || infer_database_name

          unless database_exists?(db_name)
            return error("Database '#{db_name}' does not exist. Run 'azu db:create' first.")
          end

          schema_path = @schema_file || default_schema_file

          unless File.exists?(schema_path)
            return error("Schema file not found: #{schema_path}")
          end

          if @force && (refusal = refuse_force(schema_path, db_name))
            return refusal
          end

          Logger.info("Loading schema from: #{schema_path}")
          show_database_info

          begin
            case File.extname(schema_path).downcase
            when ".cr"
              load_crystal_schema(schema_path)
            when ".sql"
              load_sql_schema(schema_path)
            else
              return error("Unsupported schema file format. Supported: .cr, .sql")
            end

            Logger.info("✓ Schema loaded successfully")
            success("Schema load completed")
          rescue ex
            error("Schema load failed: #{ex.message}")
          end
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-f FILE", "--file FILE", "Schema file (default: src/db/schema.cr)") { |value| @schema_file = value }
          parser.on("--force", "Drop the schema's tables, with their rows, and create them again (asks first)") { @force = true }
          parser.on("-y", "--yes", "With --force: do not ask for confirmation") { @yes = true }
        end

        # nil when the tables may be dropped.
        private def refuse_force(schema_path : String, db_name : String) : Result?
          unless File.extname(schema_path).downcase == ".cr"
            return usage_error("--force works with a Crystal schema. Let the SQL file drop the tables itself (pg_dump --clean --if-exists)")
          end
          destructive_refusal("Dropping every table") ||
            confirmation("Drop every table of the schema in '#{db_name}', with its rows, and create them again?", @yes, "--yes")
        end

        # Get default schema file path
        private def default_schema_file : String
          "./src/db/schema.cr"
        end

        # Load Crystal schema file: creates every table the schema declares
        private def load_crystal_schema(schema_path : String)
          Logger.info("Loading Crystal schema file...")

          script = create_schema_load_script(schema_path)
          begin
            unless ScratchFile.guard(script) { ScratchFile.run("crystal", ["run", script], output: STDOUT, error: STDERR) }.success?
              raise "schema script failed#{" (--force drops the existing tables, with their rows, and creates them again)" unless @force}"
            end
          ensure
            File.delete(script) if File.exists?(script)
          end
        end

        # Temporary script that evaluates the schema file with the project's initializers loaded
        private def create_schema_load_script(schema_path : String) : String
          schema_name, _ = detect_schema_info
          scratch_prefix = ".azu_schema_load_"

          script_content = String.build do |io|
            io << "require \"cql\"\n"
            io << "require \"#{adapter_shard}\"\n"
            if initializers?
              io << "require \"azu\"\n"
              io << "require \"./src/initializers/**\"\n"
            end
            io << "require \"./#{Path[File.expand_path(schema_path)].relative_to(Dir.current)}\"\n\n"
            # The tables that refer to others come after them, so they are dropped first
            io << "#{schema_name}.tables.values.reverse_each { |table| table.drop! rescue nil }\n" if @force
            io << "#{schema_name}.tables.each_value do |table|\n"
            io << "  table.create!\n"
            io << "end\n"
          end

          ScratchFile.create(scratch_prefix, script_content, Dir.current)
        end

        # Public test helper to access private method for testing
        def test_create_schema_load_script(schema_path : String) : String
          create_schema_load_script(schema_path)
        end

        # Load SQL schema file
        private def load_sql_schema(schema_path : String)
          Logger.info("Loading SQL schema file...")

          sql = File.read(schema_path)
          if @adapter.starts_with?("postgres")
            sql = sql.gsub(/^\\(?:un)?restrict\b[^\n]*/m, "") # psql commands newer versions of pg_dump put around a dump
            if sql.matches?(/^COPY\s[^\n;]+\sFROM\s+stdin/im)
              raise "it holds rows as COPY ... FROM stdin, which only psql reads: dump with --schema-only or --inserts, or load it with psql"
            end
          end
          execute_script(sql)
        end
      end
    end
  end
end
