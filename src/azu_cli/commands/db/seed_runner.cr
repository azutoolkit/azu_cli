module AzuCLI
  module Commands
    module DB
      # The seed files of a project and the scripts that run them.
      #
      # A seed is Crystal the project compiles with its own shards: the script loads the initializers, the schema
      # and the models first, so a seed can use them, then requires each seed that has not run and records it in
      # `seed_versions`. Order: `src/db/seed.cr` (when it holds code), `src/db/seeds/<environment>/*.cr`, then
      # `src/db/seeds/shared/*.cr`, each directory by file name.
      class Seeds
        TABLE  = "seed_versions"
        MARKER = "SEEDED "
        # A seed's name is its file name: it is written into SQL and Crystal, so nothing else is accepted.
        NAME = /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/

        record Entry, name : String, path : String

        getter environment : String

        def initialize(@environment : String, @root : String = ".")
        end

        def entries : Array(Entry)
          paths = [] of String
          legacy = File.join(@root, "src/db/seed.cr")
          paths << legacy if File.file?(legacy) && Seeds.code?(File.read(legacy))
          {@environment, "shared"}.each do |directory|
            paths.concat(Dir.glob(File.join(@root, "src/db/seeds", directory, "*.cr")).sort!)
          end
          paths.compact_map { |path| Seeds.entry(path) }.uniq!(&.name)
        end

        # The entry of a file, or nil when its name cannot be a seed's.
        def self.entry(path : String) : Entry?
          name = File.basename(path, ".cr")
          name.matches?(NAME) ? Entry.new(name, path) : nil
        end

        # Whether a file holds anything but comments and blank lines.
        def self.code?(source : String) : Bool
          source.each_line.any? { |line| !line.blank? && !line.lstrip.starts_with?('#') }
        end

        # After `header` (which loads the project and names its schema `AZU_SEED_SCHEMA`): prints one
        # `SEEDED <name>` line for each seed that has run.
        def self.status_script(header : String) : String
          <<-CRYSTAL
            #{header}
            #{table_statement}
            AZU_SEED_SCHEMA.exec_query do |connection|
              connection.query_each("SELECT seed_name FROM #{TABLE}") { |rows| puts "#{MARKER}\#{rows.read(String)}" }
            end

            CRYSTAL
        end

        # After `header`: runs each entry in order and records it. A seed that raises ends the script, so the
        # seeds before it stay recorded and the ones after it stay pending.
        def self.run_script(header : String, entries : Array(Entry)) : String
          String.build do |io|
            io << header << '\n' << table_statement << '\n'
            entries.each do |entry|
              io << "require #{relative(entry.path).inspect}\n"
              io << "AZU_SEED_SCHEMA.exec(\"DELETE FROM #{TABLE} WHERE seed_name = '#{entry.name}'\")\n"
              io << "AZU_SEED_SCHEMA.exec(\"INSERT INTO #{TABLE} (seed_name, executed_at) VALUES ('#{entry.name}', '\#{Time.utc.to_rfc3339}')\")\n"
              io << "puts \"#{MARKER}#{entry.name}\"\n"
            end
          end
        end

        # The names in the `SEEDED <name>` lines of a script's output.
        def self.seeded(output : String) : Array(String)
          output.lines.compact_map { |line| line.starts_with?(MARKER) ? line.lchop(MARKER).strip : nil }
        end

        private def self.table_statement : String
          %(AZU_SEED_SCHEMA.exec("CREATE TABLE IF NOT EXISTS #{TABLE} (seed_name VARCHAR(255) NOT NULL PRIMARY KEY, executed_at VARCHAR(40) NOT NULL)"))
        end

        # A require path relative to the project root, where the script lives.
        private def self.relative(path : String) : String
          path.starts_with?("./") || path.starts_with?('/') ? path : "./#{path}"
        end
      end
    end
  end
end
