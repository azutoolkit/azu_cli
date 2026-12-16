require "./base"

module AzuCLI
  module Commands
    # Version command to display CLI version information
    class Version < Base
      def initialize
        super("version", "Show Azu CLI version information")
      end

      def execute : Result
        return show_card if rich?

        stdout.puts "Azu CLI v#{AzuCLI::VERSION}"
        stdout.puts "Crystal #{Crystal::VERSION}"
        locked = Version.locked_shards
        {"azu", "cql", "joobq"}.each { |shard| locked[shard]?.try { |version| stdout.puts "#{shard} #{version} (shard.lock)" } }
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
        shards.each { |name, info| info["version"]?.try { |version| locked[name.as_s] = version.as_s } }
        locked
      rescue YAML::ParseException
        {} of String => String
      end
    end
  end
end
