require "json"
require "./names"

module AzuCLI
  module TypeScript
    # TypeScript types for the JSON Schemas of azu's OpenAPI document. A named schema is written once, when a type
    # first asks for it, so what no operation uses is left out.
    #
    # A property that may be missing is also allowed to be `null`: the document does not say which of the two azu
    # writes for a nil.
    class Types
      REFERENCE = "#/components/schemas/"

      private SCALARS = {"string" => "string", "integer" => "number", "number" => "number", "boolean" => "boolean", "null" => "null"}

      # The declarations of the named schemas, by name.
      getter declarations = {} of String => String

      def initialize(@schemas : Hash(String, JSON::Any), @names : Names)
        @references = {} of String => String
      end

      # The type of *schema*, for a line indented by *depth* levels.
      def type(schema : JSON::Any, depth : Int32 = 0) : String
        if reference = schema["$ref"]?
          named(reference.as_s)
        elsif constant = schema["const"]?
          constant.to_json
        elsif values = schema["enum"]?
          union(values.as_a.map(&.to_json))
        elsif any = schema["anyOf"]? || schema["oneOf"]?
          union(any.as_a.map { |one| type(one, depth) })
        elsif all = schema["allOf"]?
          all.as_a.map { |one| grouped(type(one, depth)) }.join(" & ")
        else
          plain(schema, depth)
        end
      end

      # `{ id: number; title?: string | null }`, over several lines. Each field is its name, its schema's type,
      # whether it must be there, and its description.
      def object(fields : Array(Field), depth : Int32 = 0) : String
        return "Record<string, never>" if fields.empty?
        indent = "  " * (depth + 1)
        String.build do |io|
          io << "{\n"
          fields.each do |field|
            field.description.try { |text| io << indent << "/** " << Types.comment(text) << " */\n" }
            io << indent << Names.key(field.name) << (field.required ? ": " : "?: ")
            io << (field.required ? field.type : nullable(field.type)) << ";\n"
          end
          io << "  " * depth << '}'
        end
      end

      record Field, name : String, type : String, required : Bool, description : String? = nil

      # The fields of an object schema.
      def fields(schema : JSON::Any, depth : Int32 = 0) : Array(Field)
        required = schema["required"]?.try(&.as_a.map(&.as_s)) || [] of String
        properties = schema["properties"]?.try(&.as_h) || {} of String => JSON::Any
        properties.map do |name, property|
          Field.new(name, type(property, depth + 1), required.includes?(name), property["description"]?.try(&.as_s?))
        end
      end

      def union(types : Array(String)) : String
        types = types.uniq
        return "never" if types.empty?
        types.includes?("unknown") ? "unknown" : types.join(" | ")
      end

      private def nullable(type : String) : String
        type == "unknown" || type == "null" || type.ends_with?(" | null") ? type : "#{type} | null"
      end

      # Text inside a comment: one line that cannot end it.
      def self.comment(text : String) : String
        text.gsub(/[[:cntrl:]\x{2028}\x{2029}]+/, " ").gsub("*/", "* /").strip
      end

      private def plain(schema : JSON::Any, depth : Int32) : String
        kind = schema["type"]?
        return "unknown" unless kind
        if kinds = kind.as_a?
          return union(kinds.map { |one| type(JSON::Any.new(schema.as_h.merge({"type" => one})), depth) })
        end
        case kind.as_s
        when "array"  then list(schema["items"]?.try { |items| type(items, depth) } || "unknown")
        when "object" then map_or_object(schema, depth)
        else               SCALARS[kind.as_s]? || "unknown"
        end
      end

      private def map_or_object(schema : JSON::Any, depth : Int32) : String
        found = fields(schema, depth)
        return object(found, depth) unless found.empty?
        values = schema["additionalProperties"]?
        "Record<string, #{values && values.as_h? ? type(values, depth) : "unknown"}>"
      end

      private def list(item : String) : String
        item.matches?(/\A[A-Za-z0-9_]+(\[\])*\z/) ? "#{item}[]" : "Array<#{item}>"
      end

      private def grouped(type : String) : String
        type.includes?(" | ") ? "(#{type})" : type
      end

      # The name is taken before the schema is read, so a type that refers to itself ends.
      private def named(reference : String) : String
        id = reference.lchop(REFERENCE)
        @references[id]? || begin
          name = @references[id] = @names.type(id)
          schema = @schemas[id]?
          @declarations[name] = schema ? declaration(name, schema) : "export type #{name} = unknown;"
          name
        end
      end

      private def declaration(name : String, schema : JSON::Any) : String
        found = fields(schema)
        found.empty? ? "export type #{name} = #{type(schema)};" : "export interface #{name} #{object(found)}"
      end
    end
  end
end
