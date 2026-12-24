require "./parser"
require "./names"
require "./schema_mapper"
require "./source_file"

module AzuCLI
  module OpenAPI
    # Generate JSON data-transfer models from OpenAPI schemas
    class ModelGenerator
      getter name : String
      getter schema : Schema
      getter parser : Parser

      def initialize(@name : String, @schema : Schema, @parser : Parser)
      end

      # Generates the file; the paths written.
      def generate(force : Bool = false) : Array(String)
        Names.constant(@name, "Schema")
        model_name = @name.camelcase
        file_name = @name.underscore
        output_dir = "./src/models"
        output_path = File.join(output_dir, "#{file_name}.cr")

        [SourceFile.write("model", output_path, force) { generate_model_content(model_name) }].compact
      end

      # Generate model content
      private def generate_model_content(model_name : String) : String
        properties = @schema.properties || {} of String => Schema
        required_fields = @schema.required || [] of String

        # Build property definitions
        property_defs = properties.map do |prop_name, prop_schema|
          SchemaMapper.property_definition(prop_name, prop_schema, required_fields.includes?(prop_name))
        end.join("\n")

        <<-MODEL
          require "json"

          # #{Names.comment(@schema.description || model_name)} model
          # Generated from OpenAPI schema
          struct #{model_name}
            include JSON::Serializable

          #{property_defs}

            def initialize(#{generate_initializer_params(properties, required_fields)})
          #{generate_initializer_body(properties)}
            end
          end
          MODEL
      end

      # Generate initializer parameters
      private def generate_initializer_params(properties : Hash(String, Schema), required : Array(String)) : String
        SchemaMapper.initializer_params(properties, required)
      end

      # Generate initializer body
      private def generate_initializer_body(properties : Hash(String, Schema)) : String
        # Properties are assigned automatically via @param syntax
        ""
      end
    end
  end
end
