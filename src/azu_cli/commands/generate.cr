require "../shard_file"
require "./base"
require "./generator_catalog"
require "option_parser"
require "../logger"
require "../generators/**"
require "../config/**"

module AzuCLI
  module Commands
    # Generate command for creating code from templates
    class Generate < Base
      alias Generators = AzuCLI::Generate

      property generator_type : String = ""
      property generator_name : String = ""
      property attributes : Hash(String, String) = {} of String => String
      property actions : Array(String) = [] of String
      property options : Hash(String, String) = {} of String => String
      property force : Bool = false
      property api_only : Bool = false
      property web_only : Bool = false
      property skip_tests : Bool = false
      property skip_components : Array(String) = [] of String
      property parse_error : String? = nil
      property spark : Bool = false
      property inertia : Bool = false
      property direct_uploads : Bool = false
      property demo_page : Bool = false

      def initialize
        super("generate", "Generate code from templates")
      end

      # With --json the plan is the document: {"dry_run", "written", "files": [{path, change, lines}], "undo"}.
      def native_json? : Bool
        true
      end

      protected def usage_arguments : String
        "<type> <name> [attributes] [options]"
      end

      protected def help_notes : String
        <<-TEXT
          #{GeneratorCatalog.help}
          Attributes are name:type. Types: #{SCAFFOLD_TYPES.join(", ")}.

          On a terminal the files are previewed before they are written. For a script or an agent:
          --dry-run --json shows the plan, --yes --json writes it, and azu undo reverts the last one.
          A refused name, type or option is exit code 2 and writes nothing.
          TEXT
      end

      def examples : Array(String)
        ["azu generate scaffold Post title:string content:text", "azu generate model User email:string --dry-run --json",
         "azu generate scaffold Post title:string --skip template,page", "azu generate middleware ApiGuard --type authentication --yes"]
      end

      def execute : Result
        if early = preflight
          return early
        end
        @all_args = without_ui_flags(@all_args)
        preview_args = @all_args.dup
        if result = preview_flow(preview_args)
          return result
        end

        # Detect project type and auto-set API mode
        detector = ProjectDetector.new
        if detector.api_project? && !@web_only
          @api_only = true
          Logger.debug("API project detected, using API-only mode")
        end

        # Some generators don't require a name (like auth, validate, joobq)
        generators_without_name = NAMELESS_GENERATORS

        @generator_type = positional.first? || ""

        # Show help if no generator type provided
        if @generator_type.empty?
          stdout.puts help_text
          return success
        end
        unless GeneratorCatalog.find(@generator_type.downcase)
          return usage_error("Unknown generator type: #{@generator_type}. Types: #{GeneratorCatalog::SPECS.map(&.name).join(", ")}")
        end

        if generators_without_name.includes?(@generator_type.downcase)
          case @generator_type.downcase
          when "validate"
            @generator_name = "Templates"
          when "joobq"
            @generator_name = "JoobQ"
          when "agents"
            @generator_name = "Agents"
          when "native"
            @generator_name = "Native"
          else # auth, authentication
            @generator_name = "Auth"
          end
        else
          # Validate required arguments for other generators
          if name = positional[1]?
            @generator_name = name
          else
            return usage_error("A name is required: azu generate #{@generator_type} <name>")
          end
        end

        # Parse attributes from remaining arguments
        parse_attributes

        # Check for parse errors
        if parse_err = @parse_error
          return error(parse_err)
        end

        if RESOURCE_NAMED_GENERATORS.includes?(@generator_type) && (message = Generators::Resource.name_error(@generator_name))
          return usage_error(message)
        end
        if message = input_error
          return usage_error(message)
        end
        if @options["output"]?
          return usage_error("--output is supported by client")
        end
        if @spark && @generator_type != "scaffold"
          return error("--spark is supported by scaffold; use generate spark for a live component")
        end
        if @inertia && @generator_type != "scaffold"
          return error("--inertia is supported by scaffold")
        end
        if @demo_page && !{"spark", "spark:component"}.includes?(@generator_type)
          return error("--page is supported by generate spark")
        end
        if RESOURCE_GENERATORS.includes?(@generator_type) && (provided = Generators::Field.provided(@attributes)).present?
          Logger.warn("#{provided.join(", ")} #{provided.size == 1 ? "is" : "are"} provided by the model and left out of the attributes")
        end

        # Show what we're generating
        Logger.info("Generating #{@generator_type}: #{@generator_name}")

        # Generate based on type
        case @generator_type.downcase
        when "model"
          generate_model
        when "endpoint"
          generate_endpoint
        when "service"
          generate_service
        when "request"
          generate_request
        when "contract"
          Logger.warn("'contract' generator is deprecated. Use 'request' instead.")
          generate_request
        when "page"
          generate_page
        when "job"
          generate_job
        when "joobq"
          generate_joobq_setup
        when "middleware"
          generate_middleware
        when "migration"
          generate_migration
        when "data:migration", "data_migration"
          generate_data_migration
        when "seed"
          generate_seed
        when "component"
          generate_component
        when "spark", "spark:component"
          generate_spark
        when "spark:scaffold"
          @spark = true
          generate_scaffold
        when "validator"
          generate_validator
        when "response"
          generate_response
        when "template"
          generate_template
        when "scaffold"
          generate_scaffold
        when "mailer"
          generate_mailer
        when "mailbox"
          generate_mailbox
        when "feature"
          generate_feature
        when "policy"
          generate_policy
        when "ai"
          generate_ai
        when "run"
          generate_run
        when "task"
          generate_task
        when "mcp_tool", "mcp-tool"
          generate_mcp_tool
        when "agents"
          generate_agents
        when "native"
          generate_native
        when "channel"
          generate_channel
        when "auth", "authentication"
          generate_auth
        when "api_resource", "api-resource"
          generate_api_resource
        when "validate"
          validate_templates
        else
          usage_error("Unknown generator type: #{@generator_type}")
        end
      end

      # Check if current project is API-only
      private def api_project? : Bool
        ProjectDetector.new.api_project?
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--force", "Overwrite existing files") { @force = true }
        parser.on("--redis URL", "JoobQ Redis URL without credentials") { |v| @options["redis"] = v }
        parser.on("--queue NAME", "JoobQ queue name") { |v| @options["queue"] = v }
        parser.on("--workers N", "JoobQ workers per queue") { |v| @options["workers"] = v }
        parser.on("--no-example", "Skip the JoobQ example job and queue") { @options["no-example"] = "true" }
        parser.on("--social PROVIDERS", "Authentication: social sign-in (github,google,microsoft,discord)") { |v| @options["social"] = v }
        parser.on("--percentage N", "Feature flag: on for N% of the scopes asked about") { |v| @options["percentage"] = v }
        parser.on("--owner COLUMN", "Policy: the column with the id of the person a record belongs to") { |v| @options["owner"] = v }
        parser.on("--output PATH", "Client: the file to write (default: frontend/api/client.ts)") { |v| @options["output"] = v }
        parser.on("--read-only", "MCP tool: it only reads, so it is served as a GET") { @options["read-only"] = "true" }

        parser.on("--spark", "Generate a database-backed live CRUD scaffold") { @spark = true }
        parser.on("--inertia", "Generate a scaffold whose pages are Inertia page components") { @inertia = true }
        parser.on("--direct-uploads", "Scaffold: the form sends files to the storage service itself, not through the app") { @direct_uploads = true }
        parser.on("--page", "Include a runnable demo page for a Spark component") { @demo_page = true }
        parser.on("--api-only", "Generate API-only components") { @api_only = true }
        parser.on("--web-only", "Generate web-only components") { @web_only = true }
        parser.on("--skip-tests", "Do not generate the migration (generate model)") { @skip_tests = true }
        parser.on("--skip COMPONENTS", "Skip specific components (comma-separated): model,endpoint,request,response,template,migration,page,service") do |components|
          @skip_components = components.split(",").map(&.strip.downcase)
        end
        parser.on("--strategy STRATEGY", "Authentication strategy (session)") do |strategy|
          @options["strategy"] = strategy
        end
        parser.on("--type TYPE", "Generator-specific type") do |type|
          @options["type"] = type
        end
        parser.on("--env ENV", "Seed environment (development)") { |env| @options["env"] = env }
        parser.on("--record RECORD", "Record type for validators") do |record|
          @options["record"] = record
        end
        parser.on("--dry-run", "Show the files it would write, write nothing") { @dry_run = true }
        parser.on("--yes", "Write without asking (after the preview on a terminal)") { @yes = true }
        parser.on("--check", "Type-check the project with the generated files before writing (client: exit 1 when the file is out of date, write nothing)") { @check = true }
      end

      private def parse_attributes
        # Skip the first two arguments (type and name)
        attribute_args = positional[2..]? || [] of String

        attribute_args.each do |arg|
          # Skip option flags
          next if arg.starts_with?("--")

          if arg.includes?(":")
            # Parse attribute:type format
            parts = arg.split(":", 2)
            field_name = parts[0]

            if RESOURCE_GENERATORS.includes?(@generator_type) && (message = Generators::Field.name_error(field_name))
              Logger.error(message)
              @parse_error = message
              next
            end

            # Check for duplicate field names
            if @attributes.has_key?(field_name)
              Logger.error("Duplicate field name '#{field_name}' found in attributes.")
              @parse_error = "Duplicate field name '#{field_name}'"
            else
              @attributes[field_name] = parts[1]
            end
          else
            # Treat as action for endpoints/services
            @actions << arg unless @actions.includes?(arg)
          end
        end

        # Set default actions for endpoints if none provided
        if @generator_type == "endpoint" && @actions.empty?
          @actions = ["index", "show", "create", "update", "destroy"]
        end
      end

      # Every name that becomes a constant, a method or a file name in generated code is checked before any
      # generator runs: the resource generators have their own rules, these are the others.
      IDENTIFIER = /\A[A-Za-z][A-Za-z0-9_]*\z/
      CONSTANT   = /\A[A-Z][A-Za-z0-9]*(::[A-Z][A-Za-z0-9]*)*\z/
      METHOD     = /\A[a-z_][a-z0-9_]*\z/

      private def input_error : String?
        type = @generator_type.downcase
        # An endpoint takes actions. `index:get` was read as a field and dropped, so all five actions were written.
        if type == "endpoint" && (field = @attributes.first_key?)
          return "generate endpoint takes action names (#{Generators::Endpoint::ACTIONS.join(", ")}), not '#{field}:#{@attributes[field]}'"
        end
        # A type the generators do not know was written as a text column and a String property, silently.
        if RESOURCE_GENERATORS.includes?(type)
          @attributes.each do |name, kind|
            if message = Generators::Field.new(name, kind).type_error(SCAFFOLD_TYPES)
              return message
            end
          end
        end
        if message = attachment_error(type) || direct_uploads_error(type)
          return message
        end
        # The migrations are written with `change` (cql 1.2): an older installed cql could not compile them.
        if MIGRATION_GENERATORS.includes?(type) && Utils.installed_cql_lacks?("migration/change.cr")
          return "This project's cql has no reversible migrations (`change`, cql 1.2): #{Utils::CQL_UPDATE_HINT}, then generate again"
        end
        return if NAMELESS_GENERATORS.includes?(type) || RESOURCE_NAMED_GENERATORS.includes?(type)

        return if type == "task" # its name has colons: the generator checks it
        if type == "middleware"
          return Generators::Middleware.problem(@generator_name, middleware_type)
        end
        unless @generator_name.matches?(IDENTIFIER)
          return "Invalid #{type} name '#{@generator_name}': use letters, digits and underscores, starting with a letter (it becomes a class and a file name)"
        end
        if type == "migration" && (message = Generators::Migration.problem(@generator_name, @attributes))
          return message
        end
        if type == "component" && (message = Generators::Component.error_for(@attributes))
          return message
        end
        if type == "validator" && (record = @options["record"]?) && !record.matches?(CONSTANT)
          return "Invalid --record '#{record}': it is the class the validator checks, for example User or Billing::Invoice"
        end
        if type == "mailer" && (bad = @actions.find { |action| !action.matches?(METHOD) })
          return "Invalid mailer method '#{bad}': use lowercase letters, digits and underscores (it becomes a method name)"
        end
        nil
      end

      # Why the `attachment` fields given cannot be generated here, if they cannot.
      private def attachment_error(type : String) : String?
        return unless RESOURCE_GENERATORS.includes?(type)
        return unless field = @attributes.map { |name, kind| Generators::Field.new(name, kind) }.find(&.attachment?)
        if type == "migration"
          return "'#{field.name}' is #{field.many? ? "files" : "a file"} and needs no column: add `#{field.many? ? "has_many_attached" : "has_one_attached"} :#{field.name}` to the model"
        end
        return "#{field.kind} fields need a standard scaffold, without --spark or --inertia" if @spark || @inertia || type.starts_with?("spark")
        return "This project's azu has no `azu/storage/cql`: #{AZU_UPDATE_HINT} and generate it again" unless AzuCLI::Storage.available?
        "'#{field.name}' is kept by azu/storage, which this app does not load: azu storage:install" unless AzuCLI::Storage.installed?
      end

      private def direct_uploads_error(type : String) : String?
        return unless @direct_uploads
        return "--direct-uploads is supported by scaffold" unless type == "scaffold"
        return "--direct-uploads changes a form, and an API has none: write the endpoint of azu's docs/how-to/file-handling/upload-directly.md" if @api_only || api_project?
        return "--direct-uploads needs an attachment field, for example cover:attachment" if @attributes.none? { |name, kind| Generators::Field.new(name, kind).attachment? }
        "--direct-uploads needs azu 1.36.0 or later: update azu (`shards update azu`)" unless Generators::DirectUploads.available?
      end

      # Every generator type `execute` routes (the generator plugin validates against this list)
      GENERATOR_TYPES = GeneratorCatalog.names
      # The generators that take no name
      NAMELESS_GENERATORS = GeneratorCatalog.nameless

      # The generators whose `name:type` arguments become columns, getters and form fields.
      RESOURCE_GENERATORS = %w(model migration scaffold spark spark:component spark:scaffold api_resource api-resource request page response template service endpoint)
      # Those among them whose name is the resource (a migration is named for what it does).
      RESOURCE_NAMED_GENERATORS = RESOURCE_GENERATORS - %w(migration)
      # The generators that write a schema migration (a model, its scaffold, the users and identities of auth, the agents).
      MIGRATION_GENERATORS = %w(model migration scaffold spark:scaffold api_resource api-resource auth authentication agents)
      SCAFFOLD_TYPES       = %w(string text int32 integer int64 float32 float64 float bool boolean time datetime date json uuid email url references belongs_to attachment attachments)

      # Render a generator to its appropriate output directory
      private def render_generator(generator : Teeplate::FileTree, output_dir : String)
        # Ensure the output directory exists
        Dir.mkdir_p(output_dir) unless Dir.exists?(output_dir)

        # Determine the actual output path
        target_path = File.expand_path(output_dir, Dir.current)

        Logger.info("Generating files in: #{target_path}")

        # Render the generator
        generator.render(target_path, force: @force, interactive: false, list: false, color: true)

        Logger.info("✅ Generated #{@generator_type} successfully")
      rescue ex : Exception
        Logger.error("Failed to generate #{@generator_type}: #{ex.message}")
        raise ex
      end

      # Validate Jinja templates
      private def validate_templates : Result
        Logger.info("Validating Jinja templates")

        # Look for template files in the project
        template_dirs = [
          "./public/templates",
          "./src/templates",
          "./templates",
        ]

        template_files = [] of String
        template_dirs.each do |dir|
          if Dir.exists?(dir)
            files = Dir.glob(File.join(dir, "**", "*.jinja"))
            template_files.concat(files)
          end
        end

        if template_files.empty?
          Logger.warn("No Jinja template files found in common directories")
          Logger.info("Searched in: #{template_dirs.join(", ")}")
          return success("No templates to validate")
        end

        Logger.info("Found #{template_files.size} template files to validate")

        # Validate all template files
        results = AzuCLI::Validators::JinjaValidator.validate_files(template_files)

        # Count results
        error_count = results.sum { |_, result| result.errors.size }
        warning_count = results.sum { |_, result| result.warnings.size }

        # Display results
        puts AzuCLI::Validators::JinjaValidator.summary(results)
        puts

        # Show detailed results for files with issues
        results.each do |file_path, result|
          next if !result.valid && result.warnings.empty?

          puts "File: #{file_path}"
          puts result.to_s
          puts
        end

        if error_count > 0
          Logger.error("Template validation failed with #{error_count} errors")
          error("Template validation failed")
        elsif warning_count > 0
          Logger.warn("Template validation completed with #{warning_count} warnings")
          success("Template validation completed with warnings")
        else
          Logger.info("All templates are valid")
          success("Template validation passed")
        end
      end
    end
  end
end

require "./generate/*"
