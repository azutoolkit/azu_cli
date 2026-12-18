require "yaml"
require "file_utils"
require "./config"

module AzuCLI
  # Centralized utilities module to eliminate code duplication
  # Provides common functionality used across commands and generators
  module Utils
    extend self

    # ========================================
    # Project Information Utilities
    # ========================================

    # Get project name from shard.yml
    # Returns project name or "app" as fallback
    def project_name : String
      shard_data = parse_shard_yml
      return "app" unless shard_data

      shard_data["name"]?.try(&.as_s) || "app"
    end

    # The app's module: the one src/<project>.cr declares (`azu new --module` can pick any), else the
    # shard name in PascalCase (e.g., "MyProject")
    def project_module_name : String
      app_file = File.join("src", "#{project_name}.cr")
      declared = File.read(app_file)[/^module ([A-Z][A-Za-z0-9]*)[ \t]*$/m, 1]? if File.file?(app_file)
      declared || pascal_case(project_name)
    end

    # Names of the shards the project depends on (shard.yml `dependencies`)
    def project_dependencies : Array(String)
      dependencies = parse_shard_yml.try(&.["dependencies"]?).try(&.as_h?)
      dependencies ? dependencies.keys.map(&.as_s) : [] of String
    end

    # Get binary name from shard.yml targets
    # Used by serve command to determine what to run
    def binary_name : String
      shard_data = parse_shard_yml
      return "server" unless shard_data

      targets = shard_data["targets"]?
      return "server" unless targets && targets.as_h?

      first_target = targets.as_h.keys.first?
      first_target ? first_target.as_s : "server"
    rescue
      "server"
    end

    # Check if shard.yml exists
    def has_shard_yml? : Bool
      File.exists?("./shard.yml")
    end

    # Parse shard.yml file
    # Returns YAML::Any or nil if file doesn't exist or is invalid
    private def parse_shard_yml : YAML::Any?
      return unless has_shard_yml?

      begin
        content = File.read("./shard.yml")
        YAML.parse(content)
      rescue ex : YAML::ParseException
        Logger.warn("Failed to parse shard.yml: #{ex.message}") if Config.instance.verbose
        nil
      rescue ex : Exception
        Logger.warn("Error reading shard.yml: #{ex.message}") if Config.instance.verbose
        nil
      end
    end

    # ========================================
    # Database Schema Utilities
    # ========================================

    # Whether *path* declares its schema with Azu's bridge (`AppDB = Azu::CQL.schema :app_db do`).
    def azu_bridge_schema?(path : String = schema_file_path) : Bool
      File.exists?(path) && AZU_BRIDGE_SCHEMA.matches?(File.read(path))
    end

    AZU_BRIDGE_SCHEMA = /([A-Z]\w*)\s*=\s*Azu::CQL\.schema\s+:(\w+)/

    # What to do when the project's installed CQL is older than what the CLI writes for it. A project generated
    # before the requirement moved holds cql back in its shard.yml: `shards update` alone changes nothing.
    CQL_UPDATE_HINT = "require cql `#{AzuCLI::Generate::Project::CQL_VERSION}` in shard.yml, then update cql (`shards update cql`)"

    # Whether the project's installed CQL (`lib/cql`) lacks *source* (a file under its `src/`), or *text* in it. A
    # project without `lib/cql` (shards not installed yet) lacks nothing here: the compile that needs it says so.
    def installed_cql_lacks?(source : String, text : String? = nil) : Bool
      return false unless Dir.exists?("lib/cql")
      path = File.join("lib/cql/src", source)
      return true unless File.exists?(path)
      text ? !File.read(path).includes?(text) : false
    end

    # Detect schema name from database configuration
    # Returns tuple of {schema_name, schema_symbol}
    # Matches schema patterns like: BlogDB = Azu::CQL.schema :blog_db do, CQL::Schema.define(...) or CQL::Schema.build(...)
    def detect_schema_info : {String, String}
      schema_file_path = schema_file_path()
      return {"AppDB", "app_db"} unless File.exists?(schema_file_path)

      content = File.read(schema_file_path)

      # Azu bridge: BlogDB = Azu::CQL.schema :blog_db do ... end
      if match = content.match(AZU_BRIDGE_SCHEMA)
        return {match[1], match[2]}
      end

      # Look for CQL schema definition: BlogDB = CQL::Schema.define(...) or .build(...)
      if match = content.match(/(\w+DB)\s*=\s*CQL::Schema\.(define|build)/)
        schema_name = match[1]
        schema_symbol = snake_case(schema_name)
        return {schema_name, schema_symbol}
      end

      # Fallback for older schema :SchemaName do pattern
      if match = content.match(/schema\s+:(\w+)\s+do/)
        schema_name = match[1]
        return {schema_name, snake_case(schema_name)}
      end

      # Fallback to default
      {"AppDB", "app_db"}
    rescue
      {"AppDB", "app_db"}
    end

    # Get schema file path
    def schema_file_path : String
      Config.build_path(Config::Paths::SRC, "db", "schema.cr")
    end

    # Get schema name from project
    def schema_name : String
      detect_schema_info[0]
    end

    # ========================================
    # String Case Conversion Utilities
    # ========================================

    # Convert string to snake_case
    # "MyClass" => "my_class"
    def snake_case(str : String) : String
      str.gsub(/([A-Z]+)([A-Z][a-z])/, "\\1_\\2")
        .gsub(/([a-z\d])([A-Z])/, "\\1_\\2")
        .tr("-", "_")
        .downcase
    end

    # Convert string to PascalCase
    # "my_class" => "MyClass"
    def pascal_case(str : String) : String
      str.split(/[_\-\s]/)
        .reject(&.empty?)
        .map(&.capitalize)
        .join
    end

    # Pluralize a word (simple implementation)
    # Handles common cases, may not be perfect for all words
    def pluralize(word : String) : String
      return word if word.empty?

      # Already plural?
      return word if word.ends_with?("s") && !word.ends_with?("ss")

      # Common irregular plurals
      irregular = {
        "person" => "people",
        "child"  => "children",
        "foot"   => "feet",
        "tooth"  => "teeth",
        "goose"  => "geese",
        "mouse"  => "mice",
        "man"    => "men",
        "woman"  => "women",
      }
      return irregular[word.downcase].capitalize if irregular.has_key?(word.downcase)

      # Ending rules
      if word.ends_with?("y") && !word[-2].in?('a', 'e', 'i', 'o', 'u')
        word[0..-2] + "ies"
      elsif word.ends_with?("s") || word.ends_with?("ss") || word.ends_with?("sh") ||
            word.ends_with?("ch") || word.ends_with?("x") || word.ends_with?("z")
        word + "es"
      elsif word.ends_with?("f")
        word[0..-2] + "ves"
      elsif word.ends_with?("fe")
        word[0..-3] + "ves"
      else
        word + "s"
      end
    end

    # Singularize a word (simple implementation)
    def singularize(word : String) : String
      return word if word.empty?

      # Irregular plurals
      irregular = {
        "people"   => "person",
        "children" => "child",
        "feet"     => "foot",
        "teeth"    => "tooth",
        "geese"    => "goose",
        "mice"     => "mouse",
        "men"      => "man",
        "women"    => "woman",
      }
      return irregular[word.downcase].capitalize if irregular.has_key?(word.downcase)

      # Ending rules (reverse of pluralize)
      if word.ends_with?("ies")
        word[0..-4] + "y"
      elsif word.ends_with?("ves")
        word[0..-4] + "f"
      elsif word.ends_with?("ses") || word.ends_with?("shes") || word.ends_with?("ches") ||
            word.ends_with?("xes") || word.ends_with?("zes")
        word[0..-3]
      elsif word.ends_with?("s") && !word.ends_with?("ss")
        word[0..-2]
      else
        word
      end
    end

    # ========================================
    # File and Path Utilities
    # ========================================

    # ========================================
    # Input Sanitization Utilities
    # ========================================

    # ========================================
    # Validation Utilities
    # ========================================

    # ========================================
    # Timestamp Utilities
    # ========================================

    # Generate timestamp for migrations (YYYYMMDDHHmmSS format)
    def generate_timestamp : String
      Time.local.to_s("%Y%m%d%H%M%S")
    end

    # ========================================
    # Template Variable Utilities
    # ========================================

    # ========================================
    # Process Utilities
    # ========================================

    # Run shell command and capture output
    def run_command(command : String, args : Array(String) = [] of String) : {success: Bool, output: String, error: String}
      output = IO::Memory.new
      error = IO::Memory.new

      status = Process.run(
        command,
        args,
        output: output,
        error: error
      )

      {
        success: status.success?,
        output:  output.to_s,
        error:   error.to_s,
      }
    rescue ex
      {
        success: false,
        output:  "",
        error:   ex.message || "Command failed",
      }
    end

    # ========================================
    # Dependency Checking
    # ========================================

    # ========================================
    # Security and Privacy Utilities
    # ========================================

    # ========================================
    # Version Checking Utilities
    # ========================================

    # ========================================
    # Color and Formatting Utilities
    # ========================================

    # Indent text by specified spaces
    def indent(text : String, spaces : Int32 = 2) : String
      prefix = " " * spaces
      text.split("\n").map { |line| "#{prefix}#{line}" }.join("\n")
    end

    # ========================================
    # Comparison and Sorting
    # ========================================

  end
end
