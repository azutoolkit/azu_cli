require "../base"
require "../../openapi/code_generator"
require "option_parser"

module AzuCLI
  module Commands
    module OpenAPI
      # Generate code from OpenAPI specification
      class Generate < Base
        property spec_path : String = ""
        property force : Bool = false
        property models_only : Bool = false
        property endpoints_only : Bool = false

        def initialize
          super("openapi:generate", "Generate code from OpenAPI specification")
        end

        protected def usage_arguments : String
          "<spec_path> [options]"
        end

        protected def options(parser : OptionParser) : Nil
          parser.on("--spec PATH", "The OpenAPI specification (same as the argument)") { |path| @spec_path = path }
          parser.on("--force", "Overwrite existing files") { @force = true }
          parser.on("--models-only", "Generate only models, from the component schemas") { @models_only = true }
          parser.on("--endpoints-only", "Generate only endpoints, requests and responses, from the paths") { @endpoints_only = true }
        end

        def execute : Result
          return usage_error("--models-only and --endpoints-only exclude each other") if @models_only && @endpoints_only
          return usage_error("openapi:generate takes one specification (got #{positional.join(" ")})") if positional.size > 1
          @spec_path = positional.first if @spec_path.empty? && !positional.empty?
          return usage_error("An OpenAPI specification is required: azu openapi:generate <spec_path>") if @spec_path.empty?
          return error("OpenAPI spec file not found: #{@spec_path}") unless File.file?(@spec_path)

          Logger.info("Parsing OpenAPI specification: #{@spec_path}")
          generator = AzuCLI::OpenAPI::CodeGenerator.new(@spec_path, @force)
          begin
            if @models_only
              generator.generate_models
            elsif @endpoints_only
              generator.generate_endpoints
            else
              generator.generate_all
            end
          ensure
            # Also when a name in the specification stops it halfway: the files written before that stay.
            AzuCLI::OpenAPI::SourceFile.format(generator.written)
          end
          success("Code generation completed successfully")
        rescue ex : AzuCLI::OpenAPI::Names::Invalid
          error("#{ex.message} Fix the specification; names become Crystal types, methods and file names.")
        rescue ex : Exception
          error("Failed to generate code: #{ex.message}")
        end

        protected def help_notes : String
          <<-HELP
            Generates Crystal code from an OpenAPI 3.1 specification (YAML or JSON; 3.0 with limitations):
              models in src/models/ from the component schemas
              endpoints in src/endpoints/, requests in src/requests/ and responses in src/pages/ from the paths

            An existing file is kept unless --force. A schema, property or path whose name is not a Crystal
            name is refused. The files written are formatted with `crystal tool format`.

            Exit codes: 0 generated, 1 the specification could not be read or used, 2 invalid usage.
            HELP
        end

        def examples : Array(String)
          ["azu openapi:generate openapi.yaml", "azu openapi:generate api-spec.json --force", "azu openapi:generate openapi.yaml --models-only"]
        end
      end
    end
  end
end
