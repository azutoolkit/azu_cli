require "teeplate"
require "./resource"

module AzuCLI
  module Generate
    # Migration generator that creates CQL::Migration classes
    class Migration < Teeplate::FileTree
      directory "#{__DIR__}/../templates/scaffold/src/migrations"
      OUTPUT_DIR = "./#{AzuCLI::Config::Paths::MIGRATIONS}"
      # Migration configuration properties
      property name : String
      property attributes : Hash(String, String)
      property timestamps : Bool
      property snake_case_name : String
      property timestamp : String
      property table_name : String
      property action_prefix : String
      property table_name_for_template : String
      property file_stem : String
      property id_type : String
      # Further lines of the table block, for what a field cannot say (an index over two columns).
      property table_options = [] of String

      # `table` names the table when the generator knows it; otherwise it is read from the migration name.
      def initialize(@name : String, @attributes : Hash(String, String), @timestamps : Bool = true, @id_type : String = "Int64", table : String? = nil)
        @snake_case_name = to_snake_case(@name)
        @timestamp = generate_timestamp
        @table_name = table || extract_table_name(@snake_case_name)
        @action_prefix = get_action_prefix
        @table_name_for_template = get_table_name_for_filename
        @file_stem = build_file_stem
      end

      def fields : Array(Field)
        Field.columns(@attributes)
      end

      # The `table :name do ... end` block, as the migration creates it (`create_table`, with *prefix* "create_") and
      # `src/db/schema.cr` mirrors it (`table`).
      def table_definition(indent : String = "", prefix : String = "") : String
        lines = ["#{prefix}table :#{table_name} do", "  primary :id, #{@id_type}, auto_increment: true"]
        fields.each { |field| lines << "  #{field.column}" }
        lines << "  timestamps" if @timestamps
        table_options.each { |option| lines << "  #{option}" }
        fields.each { |field| field.foreign_key.try { |foreign_key| lines << "  #{foreign_key}" } }
        lines << "end"
        lines.map { |line| "#{indent}#{line}" }.join("\n")
      end

      # Renders the migration; a create-table migration also declares its table in `src/db/schema.cr`,
      # where the models look their columns up.
      def render(output_dir : String, force : Bool = false, interactive : Bool = true, list : Bool = false, color : Bool = false)
        reject_duplicate(output_dir)
        use_unused_version(output_dir)
        super
        register_table(File.join(File.dirname(output_dir), "schema.cr")) if migration_type == "create_table"
      end

      # A second `create_posts` or `add_slug_to_posts` would define the same class again, which does not compile.
      private def reject_duplicate(output_dir : String)
        existing = Dir.glob(File.join(output_dir, "*.cr")).find { |path| File.read(path).includes?("class #{migration_class_name} <") }
        raise "A migration named #{migration_class_name} exists already (#{File.basename(existing)}); remove it or choose another name." if existing
      end

      # Two migrations generated within the same second (a scaffold, then authentication) must not share a version.
      private def use_unused_version(output_dir : String)
        version = @timestamp.to_i64
        until Dir.glob(File.join(output_dir, "#{version}_*")).empty?
          version += 1
        end
        @timestamp = version.to_s
      end

      private def register_table(schema_file : String)
        return unless File.exists?(schema_file)

        schema = File.read(schema_file)
        return if schema.matches?(/^\s*table :#{table_name} do/m)

        closing = schema.rindex(/^end\s*\z/m) || return
        File.write(schema_file, "#{schema[0...closing].rstrip}\n\n#{table_definition("  ")}\n#{schema[closing..]}")
      end

      NAME_PREFIXES = [/^create_/, /^update_/, /^delete_/, /^drop_/, /^add_.*_to_/, /^remove_.*_from_/, /^change_.*_in_/]

      # The table a migration name is about: its name without the one prefix that says what it does
      # (`create_update_logs` is about `update_logs`).
      private def extract_table_name(name : String) : String
        prefix = NAME_PREFIXES.find { |pattern| name.matches?(pattern) }
        (prefix ? name.sub(prefix, "") : name).singularize.pluralize
      end

      # Detect migration type based on name pattern
      def migration_type : String
        case @snake_case_name
        when /^add_index_to_/
          "add_index"
        when /^remove_index_from_/
          "remove_index"
        when /^add_.*_to_/
          "add_columns"
        when /^remove_.*_from_/
          "remove_columns"
        when /^change_.*_in_/
          "change_columns"
        when /^create_/
          "create_table"
        when /^update_/
          "update_table"
        when /^delete_/
          "delete_table"
        when /^drop_/
          "drop_table"
        else
          "blank"
        end
      end

      PATTERNS = "create_<table>, drop_<table>, add_<columns>_to_<table>, remove_<columns>_from_<table>, change_<columns>_in_<table>, add_index_to_<table>, remove_index_from_<table>"

      # A name that says what the migration does gets its body written. Any other name gets an empty
      # `up` and `down`: the generator does not guess a table from it. Fields with such a name have
      # nowhere to go, which is the one case refused.
      def self.problem(name : String, attributes : Hash(String, String)) : String?
        return if attributes.empty? || new(name, attributes).migration_type != "blank"

        "Migration name '#{name}' does not say where the fields go. Name it after the change: #{PATTERNS}"
      end

      # Extract table name from migration name for add/remove operations
      def target_table_name : String
        case migration_type
        when "add_columns", "remove_columns", "change_columns"
          # Extract table name from "AddXToY" or "add_x_to_y"
          parts = @snake_case_name.split(/_/)
          if parts.size >= 3 && parts[-2] == "to"
            parts.last
          else
            @table_name
          end
        when "add_index", "remove_index"
          # Extract table name from "AddIndexToX" or "add_index_to_x"
          parts = @snake_case_name.split(/_/)
          if parts.size >= 4 && parts[-2] == "to"
            parts.last
          else
            @table_name
          end
        else
          @table_name
        end
      end

      # The columns the migration changes: the fields given (`avatar_url:string`), else the words of the name between
      # the verb and the table, one column per `_and_` (`add_avatar_url_and_bio_to_users` is avatar_url and bio).
      def column_names : Array(String)
        return @attributes.keys unless @attributes.empty?

        columns_from_name
      end

      # The words between the verb and the table cut at the last separator, as `NAME_PREFIXES` finds the table.
      COLUMNS_IN_NAME = {
        "add_columns"    => /\Aadd_(.+)_to_/,
        "remove_columns" => /\Aremove_(.+)_from_/,
        "change_columns" => /\Achange_(.+)_in_/,
      }

      private def columns_from_name : Array(String)
        pattern = COLUMNS_IN_NAME[migration_type]? || return [] of String
        middle = @snake_case_name.match(pattern).try(&.[1]) || return [] of String
        middle.split("_and_").reject(&.empty?)
      end

      # Convert name to snake_case for file naming
      def snake_case_name : String
        # Convert to snake_case first, then singularize to avoid singularize lowercasing issues
        to_snake_case(@name).singularize
      end

      # Convert a string to snake_case
      private def to_snake_case(str : String) : String
        str.gsub(/([A-Z\d]+)([A-Z][a-z])/) { "#{$1}_#{$2}" }
          .gsub(/([a-z\d])([A-Z])/) { "#{$1}_#{$2}" }
          .tr("-", "_")
          .downcase
      end

      # Timestamp for the migration version: now, or one second after the newest migration already
      # in the project. Two migrations generated within the same second would otherwise share a
      # version, and `db:migrate` skips a migration whose version is already recorded.
      private def generate_timestamp : String
        format = "%Y%m%d%H%M%S"
        time = Time.utc
        newest = [OUTPUT_DIR, "./src/db/data_migrations"].flat_map { |dir| Dir.glob(File.join(dir, "*.cr")) }
          .compact_map { |path| File.basename(path)[/\A\d{14}/]? }.max?
        if newest && (last = Time.parse_utc(newest, format)) && last >= time.at_beginning_of_second
          time = last + 1.second
        end
        time.to_s(format)
      end

      # Name that follows the timestamp in the file name, and that the class is named after.
      # Create/update/delete migrations are named after their table (`create_posts`); the others keep
      # the whole name (`add_slug_to_posts`), so two of them on one table do not collide.
      private def build_file_stem : String
        case migration_type
        when "add_columns", "remove_columns", "change_columns", "add_index", "remove_index", "blank"
          to_snake_case(@name)
        else
          "#{get_action_prefix}_#{get_table_name_for_filename}"
        end
      end

      # Get migration filename
      def migration_filename : String
        "#{@timestamp}_#{file_stem}.cr"
      end

      # Get action prefix for filename based on migration type
      private def get_action_prefix : String
        case migration_type
        when "create_table"
          "create"
        when "update_table"
          "update"
        when "delete_table", "drop_table"
          "delete"
        when "add_columns"
          "add"
        when "remove_columns"
          "remove"
        when "change_columns"
          "change"
        when "add_index"
          "add_index"
        when "remove_index"
          "remove_index"
        else
          "create"
        end
      end

      # Get table name for filename
      private def get_table_name_for_filename : String
        case migration_type
        when "add_columns", "remove_columns", "change_columns", "add_index", "remove_index"
          target_table_name
        else
          @table_name
        end
      end

      # Get migration class name
      def migration_class_name : String
        file_stem.camelcase
      end
    end
  end
end
