require "../generate"

module AzuCLI
  module Commands
    # `azu generate scaffold` and `api_resource`: the steps of a CRUD resource and what `--skip` leaves out.
    class Generate < Base
      private def generate_scaffold : Result
        Logger.info("Generating scaffold (complete CRUD)")

        if @spark
          return error("Spark scaffolds need a web project") if @api_only || !ProjectDetector.new.web_project?
          return error("--skip is not supported for Spark scaffolds; all live CRUD layers are required") unless @skip_components.empty?
          if message = Generators::Spark.attributes_error(@attributes)
            return error(message)
          end
        end

        validation_result = validate_scaffold_parameters
        return validation_result unless validation_result.success?

        inertia = inertia_scaffold
        return inertia if inertia.is_a?(Result)

        generated = render_steps
        render_direct_uploads if @direct_uploads
        if inertia
          inertia.render(".").each { |path| Logger.info("  #{path}") }
          generated << "inertia pages (#{inertia.framework})"
        end

        Logger.info("✅ Scaffold generation completed")
        Logger.info("📦 Generated components: #{generated.join(", ")}")
        Logger.info("⏭️  Skipped components: #{@skip_components.join(", ")}") unless @skip_components.empty?
        Logger.info("Next: azu db:setup, then azu serve")

        success("Generated scaffold #{@generator_name} successfully")
      rescue ex : Exception
        error("Scaffold generation failed: #{ex.message}")
      end

      # Renders the components that are not skipped, and gives their names.
      private def render_steps : Array(String)
        scaffold_steps.compact_map do |component, (generators, output_dir)|
          next if should_skip_component?(component)

          generators.each do |generator|
            generator.direct_uploads = @direct_uploads if generator.is_a?(Generators::Resource)
            render_generator(generator, output_dir)
          end
          component
        end
      end

      # `--direct-uploads`: the endpoint the forms ask, once for the whole app.
      private def render_direct_uploads : Nil
        generator = Generators::DirectUploads.new(Utils.project_module_name)
        advice = generator.note
        generator.files.each_key { |path| Logger.info("  #{path}") }
        generator.render(".")
        note(advice) if advice
      end

      # `--inertia`: the generator of the Inertia read side, an error when this project cannot take it, nil without the flag.
      private def inertia_scaffold : Generators::InertiaScaffold | Result?
        return unless @inertia
        return error("--inertia and --spark are two different scaffolds: choose one") if @spark
        return error("Inertia scaffolds need a web project") if @api_only || !ProjectDetector.new.web_project?
        return error("--skip is not supported for Inertia scaffolds: its pages need every layer") unless @skip_components.empty?
        framework = Generators::InertiaScaffold.framework || return error("This is not an Inertia project (no azu/inertia, frontend/pages or @inertiajs package): create one with `azu new NAME --frontend inertia-react|inertia-vue|inertia-svelte`")
        generator = Generators::InertiaScaffold.new(@generator_name, @attributes, framework)
        generator.conflict.try { |message| return error(message) }
        generator
      rescue ex : ArgumentError
        error(ex.message.to_s)
      end

      # The generators of each scaffold component with the directory they render into. The model
      # generator also renders the migration, unless the model itself is skipped.
      private def scaffold_steps : Hash(String, Tuple(Array(Teeplate::FileTree), String))
        type = @api_only ? "api" : "web"
        steps = {} of String => Tuple(Array(Teeplate::FileTree), String)

        steps["model"] = {[Generators::Model.new(@generator_name, @attributes, generate_migration: !should_skip_component?("migration")).as(Teeplate::FileTree)], Generators::Model::OUTPUT_DIR}
        if should_skip_component?("model")
          steps["migration"] = {[Generators::Migration.new("create_#{Generators::Resource.plural(@generator_name)}", @attributes, table: Generators::Resource.plural(@generator_name)).as(Teeplate::FileTree)], Generators::Migration::OUTPUT_DIR}
        end
        endpoint_actions = @spark ? scaffold_actions.reject("index") : scaffold_actions
        # The Inertia scaffold writes the reading endpoints and their pages itself.
        endpoint_actions = Generators::InertiaScaffold::WRITES if @inertia
        steps["endpoint"] = {generators_for(endpoint_actions) { |action| Generators::Endpoint.new(@generator_name, action, type, @attributes) }, Generators::Endpoint::OUTPUT_DIR}
        steps["service"] = {generators_for(Generators::Service::ACTIONS) { |action| Generators::Service.new(@generator_name, action, @attributes, broadcast: @spark) }, Generators::Service::OUTPUT_DIR}
        steps["request"] = {generators_for(scaffold_actions) { |action| Generators::Request.new(@generator_name, action, @attributes) }, Generators::Request::OUTPUT_DIR}

        # The Inertia scaffold has no Jinja pages: its page components come from `inertia_scaffold`.
        return steps if @inertia

        if @api_only
          steps["response"] = {generators_for(Generators::Response::ACTIONS) { |action| Generators::Response.new(@generator_name, action, @attributes) }, Generators::Response::OUTPUT_DIR}
        else
          page_actions = @spark ? Generators::Page::ACTIONS.reject("index") : Generators::Page::ACTIONS
          steps["page"] = {generators_for(page_actions) { |action| Generators::Page.new(@generator_name, action, @attributes) }, Generators::Page::OUTPUT_DIR}
          steps["template"] = {generators_for(page_actions) { |action| Generators::Template.new(@generator_name, action, @attributes) }, Generators::Template::OUTPUT_DIR}
          if @spark
            steps["spark"] = {[Generators::SparkScaffold.new(@generator_name, "index", @attributes).as(Teeplate::FileTree)], Generators::SparkScaffold::OUTPUT_DIR}
          end
        end
        steps
      end

      private def generators_for(actions : Array(String), & : String -> Teeplate::FileTree) : Array(Teeplate::FileTree)
        actions.map { |action| yield(action).as(Teeplate::FileTree) }
      end

      # An API has no forms, so no `new` and `edit`.
      private def scaffold_actions : Array(String)
        @api_only ? %w[index show create update destroy] : %w[index show new create edit update destroy]
      end

      # Validate scaffold generation parameters
      private def validate_scaffold_parameters : Result
        @attributes.each do |name, type|
          if message = Generators::Field.new(name, type).type_error(SCAFFOLD_TYPES)
            return error(message)
          end
        end

        if @skip_components.size >= 7 # All components skipped
          return error("Cannot generate scaffold with all components skipped. At least one component must be generated.")
        end

        success("Scaffold validation passed")
      end

      # Helper method to check if a component should be skipped
      private def should_skip_component?(component : String) : Bool
        @skip_components.includes?(component.downcase)
      end
    end
  end
end
