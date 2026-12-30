require "json"
require "./types"

module AzuCLI
  module TypeScript
    # One operation of the document as a method of the client.
    class Operation
      getter group : String?
      property name : String
      getter method : String
      getter path : String

      def initialize(@group : String?, @name : String, @method : String, @path : String, @operation : JSON::Any, @types : Types)
      end

      # `posts.show`
      def label : String
        [group, name].compact.join('.')
      end

      # Whether the document says nothing about what the operation answers.
      def untyped? : Bool
        !no_content? && response_schema.nil? && text_type.nil?
      end

      # The type of the answer.
      def result : String
        return "void" if no_content?
        response_schema.try { |schema| @types.type(schema) } || (text_type ? "string" : "unknown")
      end

      # The fields of the argument: those of the path, the query and the body, which are one request contract in the app.
      getter fields : Array(Types::Field) do
        found = path_fields + query_fields
        body_fields.each { |field| found << field unless found.any? { |other| other.name == field.name } }
        found
      end

      # The lines of the method in an object literal, or of a class with *property*.
      def write(io : IO, input : String?, indent : String, property : Bool = false) : Nil
        io << indent << "/** " << Types.comment(description) << " */\n"
        io << indent << (property ? "readonly #{name} =" : "#{Names.key(name)}:") << " (" << arguments(input) << "): Promise<" << result << "> =>\n"
        io << indent << "  this.#send(" << method.to_json << ", " << url
        io << ", { " << call.join(", ") << " }, options)"
      end

      private def arguments(input : String?) : String
        return "options?: RequestOptions" unless input
        optional = fields.none?(&.required)
        "input: #{input}#{" = {}" if optional}, options?: RequestOptions"
      end

      private def description : String
        summary = {"summary", "description"}.compact_map { |key| @operation[key]?.try(&.as_s?) }.join(" ")
        ["#{method} #{path}", summary.presence].compact.join(": ")
      end

      # The path with its parameters put in: `"/posts/" + segment("id", input.id) + "/edit"`.
      private def url : String
        pieces = [] of String
        rest = path
        while match = rest.match(/\{(\w+)\}/)
          pieces << match.pre_match.to_json unless match.pre_match.empty?
          pieces << "segment(#{match[1].to_json}, #{Names.access("input", match[1])})"
          rest = match.post_match
        end
        pieces << rest.to_json unless rest.empty?
        pieces.join(" + ")
      end

      private def call : Array(String)
        call = ["expect: #{expected.to_json}"]
        call << "query: #{literal(query_fields)}" unless query_fields.empty?
        call << "#{json_body? ? "json" : "form"}: #{literal(body_fields)}" unless body_fields.empty?
        call
      end

      # What the answer has to be: a body that is not is an error, not a value of the wrong type.
      private def expected : String
        return "nothing" if no_content?
        return "json" if response_schema
        text_type ? "text" : "anything"
      end

      private def literal(fields : Array(Types::Field)) : String
        "{ #{fields.join(", ") { |field| "#{Names.key(field.name)}: #{Names.access("input", field.name)}" }} }"
      end

      private def parameters(place : String) : Array(JSON::Any)
        (@operation["parameters"]?.try(&.as_a) || [] of JSON::Any).select { |parameter| parameter["in"].as_s == place }
      end

      # A path parameter the request contract does not declare is a string to azu; a number is as good in an address.
      private getter path_fields : Array(Types::Field) do
        parameters("path").map do |parameter|
          type = @types.type(parameter["schema"])
          Types::Field.new(parameter["name"].as_s, type == "string" ? "string | number" : type, true)
        end
      end

      private getter query_fields : Array(Types::Field) do
        parameters("query").map do |parameter|
          schema = parameter["schema"]
          Types::Field.new(parameter["name"].as_s, @types.type(schema, 1), !!parameter["required"]?.try(&.as_bool?), schema["description"]?.try(&.as_s?))
        end
      end

      private getter body_fields : Array(Types::Field) do
        content = @operation.dig?("requestBody", "content").try(&.as_h)
        schema = content.try { |types| (types["application/json"]? || types.first_value?).try(&.["schema"]?) }
        schema ? @types.fields(schema) : [] of Types::Field
      end

      private def json_body? : Bool
        content = @operation.dig?("requestBody", "content").try(&.as_h)
        content.nil? || content.has_key?("application/json") || !content.has_key?("application/x-www-form-urlencoded")
      end

      private getter success : {String, JSON::Any}? do
        @operation["responses"]?.try(&.as_h.find { |status, _| status.starts_with?('2') })
      end

      private def no_content? : Bool
        success.try(&.first) == "204"
      end

      private def content : Hash(String, JSON::Any)
        success.try(&.last["content"]?).try(&.as_h) || {} of String => JSON::Any
      end

      # The schema of a JSON answer. Some azu releases write `{"type": "string"}` for a response they cannot describe,
      # and `{}` says the same.
      private def response_schema : JSON::Any?
        schema = content["application/json"]?.try(&.["schema"]?) || return
        schema unless schema.as_h.empty? || schema.as_h == {"type" => JSON::Any.new("string")}
      end

      private def text_type : String?
        content.first_key? unless content.has_key?("application/json")
      end
    end
  end
end
