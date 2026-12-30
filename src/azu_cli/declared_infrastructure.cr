module AzuCLI
  # What an app declares that it needs, with `Azu.infrastructure do ... end` (azu's `src/azu/infrastructure.cr`). Read from
  # the source: the declaration takes literals only, so nothing has to be compiled. Flint reads it the same way
  # (`src/flint/declared.cr` there): change the patterns in both.
  module DeclaredInfrastructure
    # `kind` is `database`, `redis` or `secret`; `variable` the environment variable that holds the address or the secret.
    # A secret's name is its variable's.
    record Resource, kind : String, name : String, variable : String, engine : String? = nil do
      SCHEMES = {"postgres" => %w[postgres postgresql], "mysql" => %w[mysql], "sqlite" => %w[sqlite3 sqlite], "redis" => %w[redis rediss]}

      # Whether the address in *value* is one of this kind. Anything is for a secret and for a database without `engine:`.
      def fits?(value : String) : Bool
        schemes = SCHEMES[kind == "redis" ? "redis" : engine]?
        schemes.nil? || schemes.includes?(value.partition(':').first.downcase)
      end

      def to_s(io : IO) : Nil
        io << variable
        io << " (" << (engine || kind) << ' ' << name << ')' unless kind == "secret"
      end
    end

    BLOCK = /\bAzu\.infrastructure(?:\s+do\b(.*?)\bend\b|\s*\{(.*?)\})/m
    VALUE = /(?::(\w+)|"([^"]*)")/
    ENTRY = /\b(database|redis|secret)\b[ (]\s*#{VALUE}((?:\s*,\s*\w+:\s*#{VALUE})*)/m
    # azu refuses anything else, and it may be an address with its password: it is not shown.
    VARIABLE = /\A[A-Za-z_][A-Za-z0-9_]*\z/

    # In the project at *root*.
    def self.read(root : String) : Array(Resource)
      Dir.glob(File.join(root, "src", "**", "*.cr")).sort!.flat_map { |file| parse(File.read(file)) }
    end

    def self.parse(source : String) : Array(Resource)
      return [] of Resource unless source.includes?("Azu.infrastructure")
      code = source.lines.map(&.sub(/(?:^|\s)#.*/, "")).join('\n')
      code.scan(BLOCK).flat_map { |block| entries(block[1]? || block[2]) }.select(&.variable.matches?(VARIABLE))
    end

    private def self.entries(body : String) : Array(Resource)
      body.scan(ENTRY).map do |entry|
        first = entry[2]? || entry[3]
        named = entry[4].scan(/(\w+):\s*#{VALUE}/).to_h { |one| {one[1], one[2]? || one[3]} }
        Resource.new(entry[1], first, named["url"]? || first, named["engine"]?)
      end
    end
  end
end
