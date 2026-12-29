require "../database"
require "./seed_runner"

module AzuCLI
  module Commands
    module DB
      # Seed database with initial data
      class Seed < Database
        property file : String?
        property verbose : Bool = false
        property force : Bool = false
        property list : Bool = false
        property status : Bool = false
        property only : String?

        def initialize
          super("db:seed", "seed the database with initial data")
        end

        def execute : Result
          db_name = @database_name || infer_database_name
          return error("Database '#{db_name}' does not exist. Run 'azu db:create' first.") unless database_exists?(db_name)

          entries = selected_entries
          return entries if entries.is_a?(Result)
          return list(entries) if @list
          return success("No seed files for environment '#{@environment}'") if entries.empty?

          executed = executed_seeds
          return error("Could not read which seeds ran: see the compiler output above") unless executed
          return show_status(entries, executed) if @status

          pending = @force ? entries : entries.reject { |entry| executed.includes?(entry.name) }
          return success("Nothing to seed: #{entries.size} seed file(s) already ran (--force runs them again)") if pending.empty?

          show_database_info if @verbose
          Logger.info("Seeding '#{db_name}' (#{@environment}): #{pending.map(&.name).join(", ")}") unless rich?
          script = Seeds.run_script(seed_script_header, pending)
          ran = ScratchFile.with(".azu_seed_", script) { |path| run_crystal_script(path, "Seed", seed_env) }
          ran ? success("Seeded #{pending.size} file(s)") : error("Seeding failed: the seeds that completed are recorded, the rest are pending")
        end

        # The seeds this run is about: `--file`, `--only`, or every seed of the environment.
        private def selected_entries : Array(Seeds::Entry) | Result
          if file = @file
            return usage_error("Seed file not found: #{file}") unless File.file?(file)
            inside = File.expand_path(file).starts_with?(File.expand_path(".") + "/")
            return usage_error("The seed file must be inside the project") unless inside
            entry = Seeds.entry(file) || return usage_error("A seed's file name is letters, digits, '_', '-' and '.'")
            return [entry]
          end

          entries = Seeds.new(@environment).entries
          return entries unless only = @only

          names = only.split(',').map(&.strip).reject(&.empty?)
          unknown = names - entries.map(&.name)
          return usage_error("No such seed: #{unknown.join(", ")}. 'azu db:seed --list' names them.") unless unknown.empty?
          entries.select { |entry| names.includes?(entry.name) }
        end

        private def list(entries : Array(Seeds::Entry)) : Result
          entries.each { |entry| stdout.puts "#{entry.name}\t#{entry.path}" }
          success
        end

        private def show_status(entries : Array(Seeds::Entry), executed : Array(String)) : Result
          entries.each { |entry| stdout.puts "#{executed.includes?(entry.name) ? "ran" : "pending"}\t#{entry.name}" }
          success
        end

        # The names recorded in `seed_versions`, read by the project itself (it has the driver); nil when the
        # script does not compile or run.
        private def executed_seeds : Array(String)?
          ScratchFile.with(".azu_seed_status_", Seeds.status_script(seed_script_header)) do |path|
            output = IO::Memory.new
            status = ScratchFile.run("crystal", ["run", path], env: seed_env, output: output, error: STDERR)
            status.success? ? Seeds.seeded(output.to_s) : nil
          end
        end

        private def seed_env : Hash(String, String)
          {"CRYSTAL_ENV" => @environment, "AZU_ENV" => @environment}
        end

        protected def options(parser : OptionParser) : Nil
          super
          parser.on("-f FILE", "--file FILE", "Run this seed file only") { |value| @file = value }
          parser.on("--verbose", "Show the database and each step") { @verbose = true }
          parser.on("--force", "Run seeds that already ran") { @force = true }
          parser.on("--list", "List the seed files") { @list = true }
          parser.on("--status", "Show which seeds ran") { @status = true }
          parser.on("--only NAMES", "Run only these seeds (comma separated)") { |value| @only = value }
        end
      end
    end
  end
end
