require "./parser"
require "./names"
require "./schema_mapper"
require "./source_file"

module AzuCLI
  module OpenAPI
    # Generate request classes from OpenAPI requestBody schemas
    class RequestGenerator
      getter resource : String
      getter action : String
      getter schema : Schema?
      getter parser : Parser

      def initialize(@resource : String, @action : String, @schema : Schema?, @parser : Parser)
      end

      # Generates the file; the paths written.
      def generate(force : Bool = false) : Array(String)
        Names.constant(@resource, "Resource")
        Names.identifier(@action, "Action")
        output_dir = "./src/requests/#{@resource}"
        file_name = "#{@resource}_#{@action}_request.cr"
        output_path = File.join(output_dir, file_name)

        [SourceFile.write("request", output_path, force) { generate_request_content }].compact
      end

      # Generate request content
      private def generate_request_content : String
        resource_class = @resource.camelcase
        request_class = "#{resource_class}::#{resource_class}#{@action.camelcase}Request"

        if schema = @schema
          properties = schema.properties || {} of String => Schema
          required_fields = schema.required || [] of String

          # Build property definitions
          property_defs = properties.map do |prop_name, prop_schema|
            SchemaMapper.property_definition(prop_name, prop_schema, required_fields.includes?(prop_name))
          end.join("\n")

          <<-REQUEST
            # Request class for #{@action} action
            # Generated from OpenAPI specification
            struct #{request_class}
              include Azu::Request
            #{property_defs}
            end
            REQUEST
        else
          # No schema, empty request
          <<-REQUEST
            # Request class for #{@action} action
            # Generated from OpenAPI specification
            struct #{request_class}
              include Azu::Request
            end
            REQUEST
        end
      end
    end
  end
end
