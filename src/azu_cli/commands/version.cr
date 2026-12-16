require "./base"

module AzuCLI
  module Commands
    # Version command to display CLI version information
    class Version < Base
      def initialize
        super("version", "Show Azu CLI version information")
      end

      def declares_options? : Bool
        true
      end

      def native_json? : Bool
        true
      end

      def execute : Result
        return usage_error("azu version takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return show_json if json?
        return show_card if rich?

        stdout.puts "Azu CLI v#{AzuCLI::VERSION}"
        stdout.puts "Crystal #{Crystal::VERSION}"
        locked = Version.locked_shards
        {"azu", "cql", "joobq"}.each { |shard| locked[shard]?.try { |version| stdout.puts "#{shard} #{version} (shard.lock)" } }
        success
      end

      # {"azu_cli", "crystal", "locked": {shard => version}}: `locked` is the project's shard.lock, {} outside one.
      private def show_json : Result
        locked = Version.locked_shards.select { |shard, _| {"azu", "cql", "joobq"}.includes?(shard) }
        stdout.puts({azu_cli: AzuCLI::VERSION, crystal: Crystal::VERSION, locked: locked}.to_json)
        success
      end

      # The CLI, the Crystal it was built with, and, inside a project, the azu and cql it is locked to.
      private def show_card : Result
        g = ui.as(UI::Rich).terminal.glyphs
        rows = [{"Azu CLI", "v#{AzuCLI::VERSION}"}, {"Crystal", "#{Crystal::VERSION} (built with)"}]
        locked = Version.locked_shards
        {"azu", "cql", "joobq"}.each { |shard| locked[shard]?.try { |version| rows << {shard, "#{version} (shard.lock)"} } }
        lines = rows.map { |(label, value)| [UI::Seg[label.ljust(10), UI::Token::Muted], UI::Seg[value]] }
        ui.panel("#{g.brand} CLI", lines, "v#{AzuCLI::VERSION}")
        success
      end

      # name => version from the shard.lock of the current directory ({} without one).
      def self.locked_shards(path : String = "shard.lock") : Hash(String, String)
        locked = {} of String => String
        return locked unless File.exists?(path)
        shards = YAML.parse(File.read(path))["shards"]?.try(&.as_h?) || return locked
        shards.each { |name, info| info["version"]?.try { |version| locked[name.to_s] = version.raw.to_s } }
        locked
      rescue YAML::ParseException
        {} of String => String
      end
    end
  end
end
