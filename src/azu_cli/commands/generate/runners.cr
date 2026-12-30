require "../generate"

module AzuCLI
  module Commands
    # `azu generate <type>`: one method per generator type, each building its generator and rendering it.
    class Generate < Base
      private def generate_model : Result
        Logger.info("Generating model with attributes: #{@attributes}")

        generator = Generators::Model.new(
          name: @generator_name,
          attributes: @attributes,
          generate_migration: !@skip_tests
        )

        render_generator(generator, Generators::Model::OUTPUT_DIR)

        # Show helpful next steps
        Logger.success("✓ Model #{@generator_name} created: src/models/#{Generators::Resource.singular(@generator_name)}.cr")
        unless @skip_tests
          Logger.success("✓ Migration created: #{AzuCLI::Config::Paths::MIGRATIONS}/*_create_#{Generators::Resource.plural(@generator_name)}.cr")
        end

        Logger.info("")
        Logger.info("Next steps:")
        Logger.info("  1. Run migrations: azu db:migrate")
        Logger.info("  2. Add validations to the request contracts in src/requests/")
        Logger.info("  3. Generate endpoints: azu generate endpoint #{@generator_name}")
        Logger.info("")
        Logger.info("Documentation: https://azutoolkit.org/docs/cql/")

        success("Generated model #{@generator_name} successfully")
      end

      # An error naming the supported actions, if any of `actions` is not one of them.
      private def unsupported_actions(actions : Array(String), supported : Array(String)) : Result?
        unsupported = actions - supported
        return if unsupported.empty?
        error("Unsupported action#{"s" if unsupported.size > 1} #{unsupported.join(", ")}. Supported actions: #{supported.join(", ")}")
      end

      private def generate_endpoint : Result
        Logger.info("Generating endpoint with actions: #{@actions}")
        if failure = unsupported_actions(@actions, Generators::Endpoint::ACTIONS)
          return failure
        end

        endpoint_type = @api_only ? "api" : "web"
        @actions.each do |action|
          render_generator(Generators::Endpoint.new(@generator_name, action, endpoint_type), Generators::Endpoint::OUTPUT_DIR)
        end

        resource_path = "/#{Generators::Resource.plural(@generator_name)}"
        Logger.success("✓ Endpoint #{@generator_name} created")

        Logger.info("")
        Logger.info("Generated endpoints:")
        @actions.each do |action|
          case action
          when "index"
            Logger.info("  GET    #{resource_path}")
          when "show"
            Logger.info("  GET    #{resource_path}/:id")
          when "new"
            Logger.info("  GET    #{resource_path}/new")
          when "create"
            Logger.info("  POST   #{resource_path}")
          when "edit"
            Logger.info("  GET    #{resource_path}/:id/edit")
          when "update"
            Logger.info("  PATCH  #{resource_path}/:id")
          when "destroy"
            Logger.info("  DELETE #{resource_path}/:id")
          end
        end

        Logger.info("")
        Logger.info("Next steps:")
        Logger.info("  1. Create the requests: azu generate request #{@generator_name} <action>")
        Logger.info("  2. Create the service layer: azu generate service #{@generator_name}")
        Logger.info("")
        Logger.info("Documentation: https://azutoolkit.org/docs/azu/")

        success("Generated endpoint #{@generator_name} successfully")
      end

      private def generate_service : Result
        Logger.info("Generating service")

        actions_to_generate = @actions.empty? ? Generators::Service::ACTIONS : @actions
        if failure = unsupported_actions(actions_to_generate, Generators::Service::ACTIONS)
          return failure
        end

        actions_to_generate.each do |action|
          generator = Generators::Service.new(@generator_name, action, @attributes)
          render_generator(generator, Generators::Service::OUTPUT_DIR)
        end

        Logger.success("✓ Services created in src/services/#{Generators::Resource.plural(@generator_name)}/")
        actions_to_generate.each do |action|
          Logger.info("  - #{action}_service.cr")
        end

        Logger.info("")
        Logger.info("Next steps:")
        Logger.info("  1. Implement business logic in each service")
        Logger.info("  2. Call services from endpoints:")
        Logger.info("     #{Generators::Resource.plural(@generator_name).camelcase}::CreateService.new.call(create_request)")
        Logger.info("")
        Logger.info("Documentation: https://azutoolkit.org/docs/azu/")

        success("Generated service #{@generator_name} successfully")
      end

      private def generate_request : Result
        Logger.info("Generating request")

        action = @actions.first? || "index"
        if failure = unsupported_actions([action], Generators::Request::ACTIONS)
          return failure
        end
        generator = Generators::Request.new(@generator_name, action, @attributes)

        render_generator(generator, Generators::Request::OUTPUT_DIR)
        success("Generated request #{@generator_name} successfully")
      end

      private def generate_page : Result
        Logger.info("Generating page with template")

        action = @actions.first? || "index"
        if failure = unsupported_actions([action], @api_only ? Generators::Response::ACTIONS : Generators::Page::ACTIONS)
          return failure
        end
        if @api_only
          render_generator(Generators::Response.new(@generator_name, action, @attributes), Generators::Response::OUTPUT_DIR)
        else
          render_generator(Generators::Page.new(@generator_name, action, @attributes), Generators::Page::OUTPUT_DIR)
          render_generator(Generators::Template.new(@generator_name, action, @attributes), Generators::Template::OUTPUT_DIR)
        end
        success("Generated page #{@generator_name} successfully")
      end

      private def generate_job : Result
        Logger.info("Generating job")

        if message = Generators::Job.error_for(@generator_name, @attributes)
          return error(message)
        end

        generator = Generators::Job.new(
          name: @generator_name,
          parameters: @attributes
        )

        render_generator(generator, Generators::Job::OUTPUT_DIR)

        # Show helpful next steps
        job_name = generator.job_struct_name
        Logger.success("✓ Job #{job_name} created: #{generator.file_path}")

        Logger.info("")
        Logger.info("Usage examples:")
        if @attributes.empty?
          Logger.info("  # Enqueue job")
          Logger.info("  #{job_name}.enqueue")
          Logger.info("")
          Logger.info("  # Schedule for later")
          Logger.info("  #{job_name}.delay(for: 5.minutes)")
        else
          params = @attributes.keys.map { |k| "#{k}: value" }.join(", ")
          Logger.info("  # Enqueue job")
          Logger.info("  #{job_name}.enqueue(#{params})")
          Logger.info("")
          Logger.info("  # Schedule for later")
          Logger.info("  #{job_name}.delay(for: 5.minutes, #{params})")
        end

        Logger.info("")
        Logger.info("Next steps:")
        Logger.info("  1. Give it a queue that the worker runs, in src/initializers/joobq.cr:")
        Logger.info("     JoobQ::QueueFactory.register_job_type(#{job_name})")
        Logger.info("     JoobQ.config.queue_configs[\"#{generator.queue}\"] = {job_class_name: \"#{job_name}\", workers: 2, throttle: nil}")
        Logger.info("  2. Implement job logic in the perform method")
        Logger.info("  3. Start worker: azu jobs:worker")
        Logger.info("")
        Logger.info("Documentation: https://azutoolkit.org/docs/joobq/")

        success("Generated job #{@generator_name} successfully")
      end

      private def generate_joobq_setup : Result
        Logger.info("Setting up JoobQ integration")

        # Get project name from current directory or options
        project_name = @options["project"]? || Dir.current.split("/").last
        redis_url = @options["redis"]? || "redis://localhost:6379"
        if message = Generators::JoobQ.redis_url_error(redis_url)
          return usage_error(message)
        end
        create_example = !@options.has_key?("no-example")
        workers = (@options["workers"]? || "3").to_i?
        return usage_error("--workers must be between 1 and 1000") unless workers && 1 <= workers <= 1000
        queue = @options["queue"]? || "default"
        return usage_error("--queue must contain letters, numbers, underscores or hyphens") unless queue.matches?(/\A[a-zA-Z0-9_-]+\z/)

        generator = Generators::JoobQ.new(
          project_name: project_name,
          redis_url: redis_url,
          default_queue: queue,
          workers: workers,
          create_example_job: create_example
        )

        # Create necessary directories
        Dir.mkdir_p("config") unless Dir.exists?("config")
        Dir.mkdir_p("src/initializers") unless Dir.exists?("src/initializers")
        Dir.mkdir_p("src/jobs") unless Dir.exists?("src/jobs")

        generator.keep_worker = File.exists?(generator.worker_file_path)
        before = generator.target_paths.to_h { |path| {path, File.exists?(path) ? File.read(path) : nil} }
        generator.render(".", force: @force, interactive: false, list: false, color: true)

        # Say what happened to each file: an existing one is replaced only with --force.
        before.each do |path, content|
          if content.nil?
            Logger.success("✓ created #{path}") if File.exists?(path)
          elsif File.read(path) != content
            Logger.success("✓ replaced #{path}")
          else
            Logger.info("  kept #{path} (it exists#{@force ? " and is the same" : "; --force replaces it"})")
          end
        end
        Logger.info("  kept #{generator.worker_file_path}: the project's worker is never replaced") if generator.keep_worker?

        Logger.info("")
        if ShardFile.dependency?("joobq")
          Logger.info("Next steps:")
        elsif ShardFile.add_dependency("joobq", "azutoolkit/joobq", Generators::JoobQ::VERSION)
          Logger.success("✓ added joobq #{Generators::JoobQ::VERSION} to shard.yml")
          Logger.info("Next steps:")
          Logger.info("   Run 'shards install'")
        else
          Logger.info("Next steps:")
          Logger.info("   Add joobq (github: azutoolkit/joobq, version: #{Generators::JoobQ::VERSION}) to shard.yml and run 'shards install'")
        end
        Logger.info("   Require the initializer in your app file, if it does not load ./initializers/**: require \"./initializers/joobq\"")
        Logger.info("   Start a worker: azu jobs:worker")
        Logger.info("   Create jobs: azu generate job YourJobName param:type")

        success("JoobQ setup completed successfully")
      end

      private def middleware_type : String
        (@options["type"]? || "authentication").downcase.tr("-", "_")
      end

      private def generate_middleware : Result
        generator = Generators::Middleware.new(name: @generator_name, middleware_type: middleware_type)
        render_generator(generator, Generators::Middleware::OUTPUT_DIR)
        Logger.info(generator.next_step)
        success("Generated middleware #{@generator_name} successfully")
      end

      private def generate_migration : Result
        Logger.info("Generating migration")

        generator = Generators::Migration.new(
          name: @generator_name,
          attributes: @attributes
        )

        render_generator(generator, Generators::Migration::OUTPUT_DIR)

        # Show helpful next steps
        Logger.success("✓ Migration created: #{AzuCLI::Config::Paths::MIGRATIONS}/#{generator.migration_filename}")

        Logger.info("")
        Logger.info("Next steps:")
        Logger.info("  1. Review the migration file")
        Logger.info("  2. Run migration: azu db:migrate")
        Logger.info("  3. Check status: azu db:status")
        Logger.info("")
        Logger.info("Rollback commands:")
        Logger.info("  azu db:rollback          # Rollback last migration")
        Logger.info("  azu db:rollback --steps 2  # Rollback last 2 migrations")
        Logger.info("")
        Logger.info("Documentation: https://azutoolkit.org/docs/cql/")

        success("Generated migration #{@generator_name} successfully")
      end

      private def generate_data_migration : Result
        Logger.info("Generating data migration")

        generator = Generators::DataMigration.new(
          name: @generator_name
        )

        render_generator(generator, Generators::DataMigration::OUTPUT_DIR)
        success("Generated data migration #{@generator_name} successfully")
      end

      private def generate_seed : Result
        environment = @options["env"]? || "development"
        generator = Generators::Seed.new(@generator_name, environment)
        render_generator(generator, Generators::Seed::OUTPUT_DIR)
        success("Generated seed file #{@generator_name} for #{environment} environment")
      end

      private def generate_component : Result
        Logger.info("Generating component")

        generator = Generators::Component.new(
          name: @generator_name,
          properties: @attributes
        )

        render_generator(generator, Generators::Component::OUTPUT_DIR)
        success("Generated component #{@generator_name} successfully")
      end

      private def generate_spark : Result
        return error("Spark components need a web project") if @api_only || !ProjectDetector.new.web_project?
        return error("Spark components take typed fields, not actions") unless @actions.empty?
        if message = Generators::Spark.attributes_error(@attributes, component: true)
          return error(message)
        end
        render_generator(Generators::Spark.new(@generator_name, @attributes, @demo_page), Generators::Spark::OUTPUT_DIR)
        success("Generated Spark component #{@generator_name}; SPARK_SECRET and the local client endpoint are configured")
      end

      private def generate_validator : Result
        Logger.info("Generating validator")

        record_type = @options["record"]? || "User"

        generator = Generators::Validator.new(
          name: @generator_name,
          record_type: record_type
        )

        render_generator(generator, Generators::Validator::OUTPUT_DIR)
        success("Generated validator #{@generator_name} successfully")
      end

      private def generate_response : Result
        Logger.info("Generating response")

        action = @actions.first? || "show"
        if failure = unsupported_actions([action], Generators::Response::ACTIONS)
          return failure
        end
        generator = Generators::Response.new(@generator_name, action, @attributes)

        render_generator(generator, Generators::Response::OUTPUT_DIR)
        success("Generated response #{@generator_name} successfully")
      end

      private def generate_template : Result
        Logger.info("Generating template")

        action = @actions.first? || "index"
        if failure = unsupported_actions([action], Generators::Page::ACTIONS)
          return failure
        end
        generator = Generators::Template.new(@generator_name, action, @attributes)

        render_generator(generator, Generators::Template::OUTPUT_DIR)
        success("Generated template #{@generator_name} successfully")
      end

      # What to do when the installed azu lacks a module a generator builds on. A project generated before the
      # requirement moved to `Project::AZU_VERSION` holds azu back in its shard.yml: `shards update` alone changes nothing.
      AZU_UPDATE_HINT = "require azu `#{AzuCLI::Generate::Project::AZU_VERSION}` in shard.yml, then update azu (`shards update azu`)"

      private def generate_mailer : Result
        Logger.info("Generating mailer")

        if Dir.exists?("lib/azu") && !File.exists?("lib/azu/src/azu/mail/mail.cr")
          return error("This project's azu has no `azu/mail`: #{AZU_UPDATE_HINT} and generate the mailer again")
        end

        generator = Generators::Mailer.new(@generator_name, @actions, async: File.exists?("src/initializers/joobq.cr"),
          previews: !Dir.exists?("lib/azu") || Mail.available?)
        written = generator.render(Generators::Mailer::OUTPUT_DIR, force: @force)
        written.each { |path| Logger.info("  #{path}") }
        list_mail_settings
        success("Generated mailer #{generator.camel_case_name} successfully")
      rescue ex : ArgumentError
        error(ex.message.to_s)
      end

      private def generate_feature : Result
        Logger.info("Generating feature flag")

        if Dir.exists?("lib/azu") && !File.exists?("lib/azu/src/azu/features/features.cr")
          return error("This project's azu has no `azu/features`: #{AZU_UPDATE_HINT} and generate the flag again")
        end

        percentage = @options["percentage"]?.try { |value| value.to_i? || return error("--percentage takes a number from 0 to 100, not #{value}") }
        generator = Generators::Feature.new(@generator_name, percentage)
        path = generator.render(".")
        Logger.info("  #{path}: #{generator.definition}")
        Logger.info("  Turn it on with Azu::Features.enable(:#{generator.name}), or #{generator.variable}=true in the environment")
        success("Generated feature flag #{generator.name} successfully")
      rescue ex : ArgumentError
        error(ex.message.to_s)
      end

      MAIL_SETTINGS = <<-ENV

        # Mail (azu/mail). Unset: mail is logged in development; a production boot is refused.
        # MAIL_URL=smtp://user:password@smtp.example.com:587
        # MAIL_FROM="App <noreply@example.com>"
        # Where people reach the app: links in a mail (`absolute_url`) start with it. Needs an azu with mail previews.
        # PUBLIC_URL=https://example.com

        ENV

      # `.env.example` is the list of settings the app reads: the mail ones join it once.
      private def list_mail_settings : Nil
        path = ".env.example"
        return unless File.exists?(path)
        return if File.read(path).includes?("MAIL_URL")
        File.write(path, File.read(path).rstrip + "\n" + MAIL_SETTINGS)
      end

      private def generate_channel : Result
        Logger.info("Generating WebSocket channel")

        if message = Generators::Channel.name_error(@generator_name)
          return error(message)
        end
        unless @actions.empty?
          return error("A channel has no actions (got #{@actions.join(", ")}): it relays every message to all its clients.")
        end

        generator = Generators::Channel.new(@generator_name)
        render_generator(generator, Generators::Channel::OUTPUT_DIR)

        Logger.success("✓ Channel #{generator.camel_case_name}Channel created: src/channels/#{generator.snake_case_name}_channel.cr")
        Logger.info("Clients connect to ws://localhost:4000#{generator.route}; change what it does in on_connect and on_message.")

        success("Generated channel #{@generator_name} successfully")
      end

      private def generate_auth : Result
        Logger.info("Generating authentication")

        if ProjectDetector.new.api_project?
          return error("Authentication is generated for web projects (session cookie). API projects have no generated authentication yet.")
        end
        if strategy = @options["strategy"]?
          return error("Unsupported strategy '#{strategy}': the generated authentication uses a session cookie only.") unless strategy == "session"
        end

        social = social_auth_generator
        return social if social.is_a?(Result)
        return add_social_sign_in(social) if social && authentication_generated?

        if conflict = Generators::Auth.conflict
          return error(conflict)
        end

        render_generator(Generators::Auth.new, Generators::Auth::OUTPUT_DIR)

        Logger.success("✓ Authentication generated: /register, /login, /logout and /account")
        return add_social_sign_in(social) if social
        Logger.info("Next steps: azu db:migrate; azu serve (SESSION_SECRET is in the git-ignored .env)")

        success("Generated authentication successfully")
      end

      # The generator for `--social`, nil without the option, or the reason it cannot run.
      private def social_auth_generator : Generators::SocialAuth | Result?
        value = @options["social"]? || return
        if Dir.exists?("lib/authly") && !File.exists?("lib/authly/src/authly/social/jwks_cache.cr")
          return error("This project's authly does not verify social ID tokens: update it (`shards update authly`, #{Generators::SocialAuth::AUTHLY_VERSION}) and run again")
        end
        if conflict = Generators::SocialAuth.conflict
          return error(conflict)
        end
        Generators::SocialAuth.new(Generators::SocialAuth.parse(value), Utils.project_module_name)
      rescue ex : ArgumentError
        error(ex.message.to_s)
      end

      # `azu generate auth` ran here before: `--social` then adds only the social sign-in.
      private def authentication_generated? : Bool
        File.exists?("src/models/user.cr") && File.exists?("src/initializers/session.cr") &&
          File.read("src/initializers/session.cr").starts_with?(Generators::Auth::INITIALIZER_MARKER)
      end

      private def add_social_sign_in(generator : Generators::SocialAuth) : Result
        generator.render(".").each { |path| Logger.info("  #{path}") }
        Logger.success("✓ Social sign-in generated: /auth/:provider and /auth/:provider/callback (#{generator.providers.join(", ")})")
        names = generator.providers.flat_map { |provider| generator.variables(provider).to_a }
        Logger.info("Next steps: shards install; azu db:migrate; set #{names.join(", ")} (see .env.example) and register APP_URL/auth/<provider>/callback with each provider")
        success("Generated social sign-in successfully")
      end

      private def generate_api_resource : Result
        Logger.info("Generating API resource (complete REST API)")

        @api_only = true
        generate_scaffold
      end
    end
  end
end
