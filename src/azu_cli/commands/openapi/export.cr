require "../base"
require "../../openapi/exporter"
require "option_parser"
require "yaml"
require "json"

module AzuCLI
  module Commands
    module OpenAPI
      # Writes the OpenAPI 3.1 document of the application in the current directory. The document is the one
      # `Azu::OpenAPI` builds from the endpoint contracts, so the application's code is compiled to get it.
      class Export < Base
        FORMATS = ["yaml", "json"]

        property output_path : String = "openapi.yaml"
        property format : String = "yaml"
        property project_name : String = ""
        property version : String = "1.0.0"

        # Replaced in specs: (app file, title, version) -> the document as JSON.
        class_property loader : Proc(String, String, String, String) = ->(app_file : String, title : String, version : String) do
          AzuCLI::OpenAPI::Exporter.new(app_file).run(title, version)
        end

        @format_given = false

        def initialize
          super("openapi:export", "Export the OpenAPI document of the application")
        end

        def declares_options? : Bool
          true
        end

        protected def options(parser : OptionParser) : Nil
          parser.on("--output PATH", "Output file (default: openapi.yaml)") { |path| @output_path = path }
          parser.on("--format FORMAT", "yaml or json (default: from the file extension, else yaml)") do |format|
            @format = format.downcase
            @format_given = true
          end
          parser.on("--project NAME", "API title (default: the shard name)") { |name| @project_name = name }
          parser.on("--version VERSION", "API version (default: 1.0.0)") { |version| @version = version }
        end

        def parse_args(args : Array(String))
          @format_given = false
          super
          infer_format unless @format_given
        end

        def execute : Result
          return usage_error("openapi:export takes no arguments (got #{positional.join(" ")})") unless positional.empty?
          return usage_error("Unknown format '#{@format}': use #{FORMATS.join(" or ")}") unless FORMATS.includes?(@format)

          app_file = "./src/#{Utils.project_name}.cr"
          return Result.error("#{app_file} not found: run 'azu openapi:export' in the root of an Azu project") unless File.exists?(app_file)

          title = @project_name.empty? ? Utils.project_name : @project_name
          document = JSON.parse(self.class.loader.call(app_file, title, @version))
          write(document)
          stdout.puts "OpenAPI document written to #{@output_path}"
          success
        rescue ex : AzuCLI::OpenAPI::Exporter::Error
          Result.error(ex.message.to_s)
        end

        private def write(document : JSON::Any) : Nil
          Dir.mkdir_p(File.dirname(@output_path))
          File.write(@output_path, @format == "json" ? document.to_pretty_json + "\n" : document.to_yaml)
        rescue ex : File::Error
          raise AzuCLI::OpenAPI::Exporter::Error.new("cannot write #{@output_path}: #{ex.message}")
        end

        private def infer_format : Nil
          case File.extname(@output_path)
          when ".json"         then @format = "json"
          when ".yaml", ".yml" then @format = "yaml"
          end
        end

        protected def help_notes : String
          <<-HELP
          Writes the OpenAPI 3.1 document of the application: every route of an Azu::Endpoint (scopes and mounted
          apps included), its parameters, request bodies with their validation rules, and response schemas. The
          document is built by Azu::OpenAPI from the endpoint contracts, so the application's code is compiled
          and loaded (the server is not started); the first run takes as long as a build. That runs the top-level
          code of src/<project>.cr; do not point it at a production environment.

          Exit codes: 0 success, 1 the application could not be loaded, 2 invalid usage.
          HELP
        end

        def examples : Array(String)
          ["azu openapi:export", "azu openapi:export --output docs/openapi.json", %(azu openapi:export --project "Blog API" --version 2.0.0)]
        end
      end
    end
  end
end
