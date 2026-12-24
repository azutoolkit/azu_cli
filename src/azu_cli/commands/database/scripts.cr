require "../database"

module AzuCLI
  module Commands
    # The Crystal scripts the database commands run in the project (migrate, seed, applied versions) and how their output is shown.
    abstract class Database < Base
      # What a migration or seed script printed, sorted for a card: the migrations CQL's table lists, the log lines of
      # the app it loads (`2026-10-27T17:59:41Z  INFO - ...`), and anything else it printed.
      class ScriptOutput
        LOG_LINE      = /\A\d{4}-\d\d-\d\dT[\d:.]+Z\s+([A-Z]+) - (.*)\z/
        MIGRATION_ROW = /\A\s*│\s*(✔|✗)\s*│\s*(\S+)\s*│\s*(\d+)\s*│/
        BOX           = /\A\s*[┌├└│]/
        # Lines the azu migrate script prints before `up`: the plan marker, then one per migration it will apply.
        PLAN    = "AZU_PLAN"
        PENDING = "AZU_PENDING"

        # The migrations the script said it would apply ({version, name}), nil when it said nothing.
        getter planned : Array({String, String})?

        getter migrations = [] of {Bool, String, String}
        getter warnings = [] of String
        getter printed = [] of String

        def initialize(lines : Array(String))
          lines.each do |line|
            next if line.blank?
            if line.strip == PLAN
              @planned = [] of {String, String}
            elsif line.starts_with?("#{PENDING} ")
              _, version, name = line.split(' ', 3)
              (@planned ||= [] of {String, String}) << {version, name.split("::").last}
            elsif row = MIGRATION_ROW.match(line)
              migrations << {row[1] == "✔", row[2], row[3]}
            elsif log = LOG_LINE.match(line)
              warnings << log[2] if {"WARN", "ERROR", "FATAL"}.includes?(log[1])
            elsif !line.matches?(BOX)
              printed << line.rstrip
            end
          end
        end

        # "applied CreatePosts, AddTagsToPosts", "rolled back CreatePosts", or "done".
        def summary : String
          if plan = planned
            return plan.empty? ? "nothing to do: up to date" : "applied #{plan.map(&.[1]).join(", ")}"
          end
          return "done" if migrations.empty?
          applied, rolled_back = migrations.partition(&.[0])
          [{"applied", applied}, {"rolled back", rolled_back}].reject(&.[1].empty?).join("; ") do |(verb, rows)|
            "#{verb} #{rows.map(&.[1]).join(", ")}"
          end
        end

        # The line a running task shows: a log line's message, without its time and level.
        def self.note(line : String) : String
          return "planning" if line.strip == PLAN || line.starts_with?("#{PENDING} ")
          LOG_LINE.match(line).try(&.[2]) || line.strip
        end
      end

      # Runs `crystal run script`. On a terminal it is a task of a card that lists the migrations the script applied
      # or rolled back; warnings and what the script printed follow the card, and all of its output, on stderr, when
      # it failed. Elsewhere the output passes through.
      protected def run_crystal_script(script : String, task_name : String, env : Hash(String, String)? = nil) : Bool
        return Process.run("crystal", ["run", script], env: env, output: STDOUT, error: STDERR).success? unless rich?

        lines = [] of String
        ok = false
        g = ui.as(UI::Rich).terminal.glyphs
        ui.group("#{task_name} #{g.dot} #{@database_name || infer_database_name}") do
          ui.task(task_name, "compiling") do |task|
            reader, writer = IO.pipe
            process = Process.new("crystal", ["run", script], env: env, output: writer, error: writer)
            writer.close
            reader.each_line do |line|
              lines << line
              next if line.blank?
              task.detail = "running" if task.detail == "compiling"
              task.note = ScriptOutput.note(line)
            end
            ok = process.wait.success?
            next task.fail("crystal run failed") unless ok

            output = ScriptOutput.new(lines)
            task.finish(detail: output.summary)
          end
        end
        return ok.tap { lines.each { |line| STDERR.puts line } } unless ok

        output = ScriptOutput.new(lines)
        output.warnings.each { |warning| ui.warn(warning) }
        output.printed.first(40).each { |line| ui.note("  #{line}") }
        ok
      end

      # Header shared by the temporary runner scripts (migrate, rollback, verify, data:migrate).
      #
      # Azu is required first (as in the application's main file: `azu/cql` needs `Azu::CONFIG`),
      # then the initializers are loaded before the schema so `CQL.config` and `Azu::CQL` exist when
      # `src/db/schema.cr` is evaluated: the schema takes its URL, adapter and pool from CQL's
      # configuration. A schema declared with Azu's bridge is generated: after each migration run the
      # migrator rewrites the file from the database under `schema_file_header`, which keeps the
      # bridge's declaration (no URI in the file). Any other schema file is left alone.
      # *regenerate_schema*: whether the migrator rewrites `src/db/schema.cr` from the database after it migrates or
      # rolls back. Only the commands that leave the database changed ask for it: a test that applies and rolls back
      # a migration (`db:verify`, `migrate --test-rollback`) must not leave the file without its newest table.
      protected def migrator_script_header(migrations_glob : String = "./#{AzuCLI::Config::Paths::MIGRATIONS}/*",
                                           regenerate_schema : Bool = false) : String
        schema_name, schema_symbol = detect_schema_info

        String.build do |io|
          io << "require \"cql\"\n"
          io << "require \"#{adapter_shard}\"\n"
          if initializers?
            io << "require \"azu\"\n"
            io << "require \"./src/initializers/**\"\n"
          end
          io << "require \"./src/db/schema.cr\"\n"
          io << "require \"#{migrations_glob}\"\n\n"
          io << migrator_config_line(schema_name, schema_symbol, regenerate_schema)
          io << "migrator = #{schema_name}.migrator(config)\n\n"
        end
      end

      # The opening of a generated `src/db/schema.cr`: the migrator writes the tables and the closing `end` after it.
      def self.schema_file_header(schema_name : String, schema_symbol : String) : String
        "# Generated from the database by `azu db:migrate` and `azu db:rollback`: do not edit, change it with a migration.\n" \
        "# URL, adapter and pool settings come from CQL.config (src/initializers/cql_config.cr).\n" \
        "#{schema_name} = Azu::CQL.schema :#{schema_symbol} do"
      end

      # The schema file is regenerated only under the bridge's declaration, and only by a CQL that can write that
      # declaration (`schema_header`, 1.2.1): an older one would write `CQL::Schema.define` over it.
      private def migrator_config_line(schema_name : String, schema_symbol : String, regenerate_schema : Bool) : String
        path = Utils.schema_file_path
        if !regenerate_schema || !Utils.azu_bridge_schema?(path) || Utils.installed_cql_lacks?("migrator_config.cr", "schema_header")
          return "config = CQL::MigratorConfig.new(auto_sync: false)\n\n"
        end
        header = Database.schema_file_header(schema_name, schema_symbol)
        "config = CQL::MigratorConfig.new(schema_file_path: #{path.inspect}, schema_header: #{header.inspect})\n\n"
      end

      # Creates or drops the database with CQL (`CQL::Database.create` / `.drop`), in a script compiled and run in the
      # project, so the project's own CQL checks the name, quotes it and, for a drop, refuses a protected environment
      # (production, unless CQL_ALLOW_DESTRUCTIVE=1). The URL, which can hold a password, is passed in the
      # environment and never written to the script.
      protected def run_database_task(task : DatabaseTask, db_name : String) : Bool
        if Utils.installed_cql_lacks?("database_admin.cr")
          raise "This project's cql cannot create or drop a database (`CQL::Database`, cql 1.2): #{Utils::CQL_UPDATE_HINT}"
        end
        script = ScratchFile.create(".azu_db_#{task.to_s.downcase}_", database_task_script(task), Dir.current)
        ScratchFile.guard(script) do
          env = {DATABASE_TASK_URL => database_connection_url(db_name), "CRYSTAL_ENV" => @environment}
          run_crystal_script(script, task.to_s, env)
        end
      end

      # A server database is created and dropped by CQL in a script compiled in the project; a SQLite database is
      # its file, which the CLI makes and removes itself, so a project needs no compile for it.
      protected def create_database(db_name : String) : Nil
        return create_sqlite_database(db_name) if sqlite?
        raise "Failed to create database '#{db_name}'" unless run_database_task(DatabaseTask::Create, db_name)
      end

      protected def drop_database(db_name : String) : Nil
        return drop_sqlite_database(db_name) if sqlite?
        raise "Failed to drop database '#{db_name}'" unless run_database_task(DatabaseTask::Drop, db_name)
      end

      enum DatabaseTask
        Create
        Drop
      end

      DATABASE_TASK_URL = "AZU_TASK_DATABASE_URL"

      def database_task_script(task : DatabaseTask) : String
        String.build do |io|
          io << "require \"cql\"\n"
          io << "require \"#{adapter_shard}\"\n\n"
          io << "url = ENV[#{DATABASE_TASK_URL.inspect}]\n"
          io << "adapter = CQL::Adapter::#{cql_adapter}\n"
          io << "begin\n"
          if task.create?
            io << "  CQL::Database.create(url, adapter)\n"
          else
            # `force` ends the other sessions first, PostgreSQL 13 and later (DROP DATABASE ... WITH (FORCE)).
            io << "  CQL::Database.drop(url, adapter#{", force: true" if cql_adapter == "Postgres"})\n"
          end
          # CQL's message is the answer (a protected environment names CQL_ALLOW_DESTRUCTIVE); its trace is not.
          io << "rescue error\n"
          io << "  STDERR.puts error.message\n"
          io << "  exit 1\n"
          io << "end\n"
        end
      end

      # The `CQL::Adapter` member for the project's adapter.
      protected def cql_adapter : String
        adapter_shard == "mysql" ? "MySql" : "Postgres"
      end

      # What a seed script starts with: the project's configuration, schema and models, and the schema under the
      # name the seed scripts use.
      protected def seed_script_header : String
        schema_name, _ = detect_schema_info

        String.build do |io|
          io << "require \"cql\"\n"
          io << "require \"#{adapter_shard}\"\n"
          if initializers?
            io << "require \"azu\"\n"
            io << "require \"./src/initializers/**\"\n"
          end
          io << "require \"./src/db/schema.cr\"\n"
          io << "require \"./src/models/**\"\n" unless Dir.glob("./src/models/**/*.cr").empty?
          io << "AZU_SEED_SCHEMA = #{schema_name}\n"
        end
      end

      # Shard that provides the database driver for the configured adapter
      protected def adapter_shard : String
        case @adapter
        when "mysql"
          "mysql"
        when "sqlite", "sqlite3"
          "sqlite3"
        else
          "pg"
        end
      end

      # Whether the project has initializers to load (they configure CQL)
      protected def initializers? : Bool
        !Dir.glob("./src/initializers/*.cr").empty?
      end

      # Versions recorded in `cql_schema_migrations`, oldest first.
      #
      # The CLI links only the PostgreSQL driver, so for SQLite and MySQL the project reads them itself
      # (a runner script, like the migrations). A missing table is "nothing applied yet"; any other
      # failure is reported rather than shown as an empty list.
      protected def applied_migration_versions : Array(Int64)
        return applied_versions_from_project if {"sqlite", "sqlite3", "mysql"}.includes?(@adapter)

        versions = [] of Int64
        query_database("SELECT version FROM cql_schema_migrations ORDER BY version") do |rows|
          rows.each { versions << rows.read(Int64) }
        end
        versions
      rescue ex
        warn_unreadable_migrations(ex.message)
        [] of Int64
      end

      private def applied_versions_from_project : Array(Int64)
        script = applied_versions_script
        output = IO::Memory.new
        error = IO::Memory.new
        status = Process.run("crystal", ["run", script], output: output, error: error)
        unless status.success?
          warn_unreadable_migrations(error.to_s.lines.last?)
          return [] of Int64
        end
        output.to_s.lines.compact_map { |line| line.starts_with?("APPLIED ") ? line[8..].to_i64? : nil }.sort!
      ensure
        File.delete(script) if script && File.exists?(script)
      end

      private def applied_versions_script : String
        scratch_prefix = ".azu_applied_"
        ScratchFile.create(scratch_prefix, migrator_script_header + "migrator.applied_migrations.each { |migration| puts \"APPLIED \#{migration.version}\" }\n", Dir.current)
      end

      private def warn_unreadable_migrations(message : String?)
        return if message.nil? || message.matches?(/does not exist|doesn't exist|no such table/i)
        Logger.warn("Could not read the applied migrations: #{message}")
      end

      # Public test helper to access private method for testing
      def test_applied_versions_script : String
        applied_versions_script
      end
    end
  end
end
