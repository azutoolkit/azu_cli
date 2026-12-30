require "json"
require "yaml"
require "./declared_infrastructure"

module AzuCLI
  # What a project is made of, read from its files without compiling it: the first thing an agent (or a person
  # new to the code) asks. Routes come from the endpoint files as written; `azu routes --json` is the compiled truth.
  class ProjectContext
    VERSION = 1
    VERBS   = %w[get post put patch delete head options ws]
    LOCKED  = %w[azu cql joobq session]

    record Route, method : String, path : String, endpoint : String, request : String?, response : String?, file : String do
      include JSON::Serializable
    end
    record Model, name : String, table : String?, file : String do
      include JSON::Serializable
    end
    record Migration, version : String, name : String, file : String do
      include JSON::Serializable
    end
    record Resource, kind : String, name : String, variable : String, engine : String?, set : Bool do
      include JSON::Serializable
    end
    record Variable, name : String, set : Bool do
      include JSON::Serializable
    end

    def initialize(@root : String = Dir.current, @environment : Proc(String, String?) = ->(name : String) { ENV[name]? })
    end

    def project? : Bool
      File.file?(path("shard.yml"))
    end

    def name : String
      shard["name"]?.try(&.as_s?) || File.basename(File.expand_path(@root))
    end

    def module_name : String
      source = read("src/#{name}.cr")
      source.try(&.[/^module ([A-Z][A-Za-z0-9]*)[ \t]*$/m, 1]?) || name.split(/[_\-]/).map(&.capitalize).join
    end

    # web: it renders templates; api: endpoints only; cli: neither azu nor endpoints.
    def kind : String
      return "cli" unless dependencies.includes?("azu")
      Dir.exists?(path("public/templates")) ? "web" : "api"
    end

    def dependencies : Array(String)
      shard["dependencies"]?.try(&.as_h?).try(&.keys.map(&.to_s)) || [] of String
    end

    # shard => version from shard.lock, for the shards the generators target.
    def locked : Hash(String, String)
      shards = read("shard.lock").try { |text| YAML.parse(text).as_h?.try(&.[YAML::Any.new("shards")]?).try(&.as_h?) } || return {} of String => String
      LOCKED.each_with_object({} of String => String) do |shard, found|
        shards[YAML::Any.new(shard)]?.try(&.as_h?).try(&.[YAML::Any.new("version")]?).try { |version| found[shard] = version.raw.to_s }
      end
    rescue YAML::ParseException
      {} of String => String
    end

    def database_adapter : String?
      {"pg" => "postgresql", "mysql" => "mysql", "sqlite3" => "sqlite"}.each do |shard, adapter|
        return adapter if dependencies.includes?(shard)
      end
      nil
    end

    def schema_name : String?
      read("src/db/schema.cr").try(&.[/([A-Z]\w*)\s*=\s*(?:Azu::CQL\.schema|CQL::Schema\.(?:define|build))/, 1]?)
    end

    def migrations : Array(Migration)
      files("src/db/migrations/*.cr").compact_map do |file|
        match = File.basename(file, ".cr").match(/\A(\d+)_(.+)\z/) || next
        Migration.new(match[1], match[2], file)
      end
    end

    def models : Array(Model)
      files("src/models/**/*.cr").compact_map do |file|
        source = read(file) || next
        next unless source.includes?("CQL::ActiveRecord::Model") || source.includes?("CQL::Model")
        name = source[/^\s*(?:class|struct)\s+([A-Z][\w:]*)/m, 1]? || next
        Model.new(name, source[/db_context\s+[^\n]*?:(\w+)/, 1]?, file)
      end
    end

    def routes : Array(Route)
      files("src/endpoints/**/*.cr").flat_map do |file|
        source = read(file) || next [] of Route
        endpoint = qualified(source) || next [] of Route
        contract = source.match(/include\s+Azu::Endpoint\(\s*([^,()]+(?:\([^)]*\))?)\s*,\s*([^\n]+?)\s*\)\s*$/m)
        source.scan(/^\s*(#{VERBS.join("|")})\s+"([^"]+)"/m).map do |verb|
          Route.new(verb[1] == "ws" ? "WEBSOCKET" : verb[1].upcase, verb[2], endpoint, contract.try(&.[1]), contract.try(&.[2]), file)
        end
      end
    end

    def jobs : Array(String)
      type_names("src/jobs/**/*.cr")
    end

    def channels : Array(String)
      type_names("src/channels/**/*.cr")
    end

    # The names .env.example lists (commented ones included) and whether the environment or a .env file sets
    # each one. Never a value.
    def variables : Array(Variable)
      example = read(".env.example") || return [] of Variable
      example.scan(/^\s*#?\s*([A-Z][A-Z0-9_]*)=/m).map(&.[1]).uniq!.map { |name| Variable.new(name, set?(name)) }
    end

    # What the app declares with `Azu.infrastructure`, by the names of its variables. Never a value.
    def infrastructure : Array(Resource)
      DeclaredInfrastructure.read(@root).map do |one|
        Resource.new(one.kind, one.name, one.variable, one.engine, set?(one.variable))
      end
    end

    private def set?(name : String) : Bool
      !@environment.call(name).to_s.empty? || local_names.includes?(name)
    end

    private getter local_names : Array(String) do
      %w[.env .env.local].flat_map { |file| read(file).try(&.scan(/^\s*([A-Z][A-Z0-9_]*)=\S/m).map(&.[1])) || [] of String }
    end

    def agent_files : Array(String)
      %w[AGENTS.md CLAUDE.md .mcp.json].select { |file| File.file?(path(file)) }
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "v", VERSION
        json.field "project" do
          json.object do
            json.field "name", name
            json.field "module", module_name
            json.field "type", kind
            json.field "entry", "src/#{name}.cr"
          end
        end
        json.field "versions", locked
        json.field "database" do
          json.object do
            json.field "adapter", database_adapter
            json.field "schema", schema_name
            json.field "migrations", migrations
          end
        end
        json.field "models", models
        json.field "routes", routes
        json.field "jobs", jobs
        json.field "channels", channels
        json.field "infrastructure", infrastructure
        json.field "environment", variables
        json.field "agent_files", agent_files
        json.field "next" do
          json.object do
            json.field "discover", "azu commands --json"
            json.field "routes", "azu routes --json"
            json.field "migrations", "azu db:status --json"
            json.field "health", "azu doctor --json"
            json.field "test", "azu test"
            json.field "verify", "azu verify --json"
          end
        end
      end
    end

    def to_text : String
      String.build do |text|
        text << name << " (" << kind << ", module " << module_name << ")\n"
        locked.each { |shard, version| text << "  " << shard << " " << version << "\n" }
        text << "\nDatabase: " << (database_adapter || "none") << ", " << migrations.size << " migration(s)\n"
        section(text, "Models", models.map { |model| "#{model.name} (#{model.table || "no table"})  #{model.file}" })
        section(text, "Routes (as written in src/endpoints)", routes.map { |route| "#{route.method.ljust(9)} #{route.path}  #{route.endpoint}" })
        section(text, "Jobs", jobs)
        section(text, "Channels", channels)
        section(text, "Infrastructure", infrastructure.map { |one| "#{one.kind} #{one.name}  #{one.variable} #{one.set ? "set" : "not set"}" })
        section(text, "Environment (.env.example)", variables.map { |variable| "#{variable.name}  #{variable.set ? "set" : "not set"}" })
      end
    end

    private def section(text : String::Builder, title : String, lines : Array(String)) : Nil
      return if lines.empty?
      text << "\n" << title << ":\n"
      lines.each { |line| text << "  " << line << "\n" }
    end

    # `module Blog` + `struct Posts::CreateEndpoint` is Blog::Posts::CreateEndpoint.
    private def qualified(source : String) : String?
      type = source[/^\s*(?:class|struct)\s+([A-Z][\w:]*)/m, 1]? || return
      modules = source.scan(/^\s*module\s+([A-Z][\w:]*)/m).map(&.[1])
      (modules << type).join("::")
    end

    private def type_names(pattern : String) : Array(String)
      files(pattern).compact_map { |file| read(file).try { |source| qualified(source) } }
    end

    # shard.yml as a mapping ({} when it is missing, broken or not a mapping).
    private def shard : Hash(String, YAML::Any)
      mapping = read("shard.yml").try { |text| YAML.parse(text).as_h? } || return {} of String => YAML::Any
      mapping.transform_keys(&.to_s)
    rescue YAML::ParseException
      {} of String => YAML::Any
    end

    private def path(relative : String) : String
      File.join(@root, relative)
    end

    private def read(relative : String) : String?
      file = path(relative)
      File.file?(file) ? File.read(file) : nil
    rescue File::Error
      nil
    end

    # Project files matching the pattern, relative to the root, in name order.
    private def files(pattern : String) : Array(String)
      Dir.glob(path(pattern)).sort!.map(&.lchop(@root).lchop("/"))
    end
  end
end
