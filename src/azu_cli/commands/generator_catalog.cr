module AzuCLI
  module Commands
    # One generator of `azu generate`: the names it answers to, what follows the name, what it writes and an
    # example. The help, `azu commands`, completion and the MCP bridge read this list, so a generator is
    # described in one place.
    record GeneratorSpec, name : String, arguments : String, summary : String, example : String,
      aliases : Array(String) = [] of String, takes_name : Bool = true do
      def names : Array(String)
        [name] + aliases
      end

      def signature : String
        [name, takes_name ? "<name>" : nil, arguments.presence].compact.join(' ')
      end

      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "name", name
          json.field "aliases", aliases
          json.field "takes_name", takes_name
          json.field "arguments", arguments
          json.field "summary", summary
          json.field "example", example
        end
      end
    end

    module GeneratorCatalog
      SPECS = [
        GeneratorSpec.new("scaffold", "[attr:type] [--spark|--inertia|--direct-uploads]", "CRUD: model, migration, endpoints, services, requests, pages, templates",
          "azu generate scaffold Post title:string content:text published:bool"),
        GeneratorSpec.new("model", "[attr:type]", "CQL model with its migration",
          "azu generate model User name:string email:string age:int32"),
        GeneratorSpec.new("endpoint", "[actions]", "Endpoints for the actions (index show new create edit update destroy)",
          "azu generate endpoint Users index show"),
        GeneratorSpec.new("service", "[method:return_type]", "Service class for business logic",
          "azu generate service UserService create:User update:User"),
        GeneratorSpec.new("request", "[attr:type]", "Request contract (Azu::Request)",
          "azu generate request UserRequest name:string email:string", aliases: ["contract"]),
        GeneratorSpec.new("response", "[attr:type]", "Response class for API endpoints",
          "azu generate response UserResponse name:string email:string"),
        GeneratorSpec.new("page", "[attr:type]", "Page response (web) or JSON response (api) with its template",
          "azu generate page UserProfile name:string email:string"),
        GeneratorSpec.new("template", "[attr:type]", "Jinja template file",
          "azu generate template UserProfile name:string email:string"),
        GeneratorSpec.new("api_resource", "[attr:type]", "Complete REST API resource",
          "azu generate api_resource Post title:string content:text", aliases: ["api-resource"]),
        GeneratorSpec.new("migration", "[attr:type]", "Database migration (create_<table>, add_<columns>_to_<table>, ...)",
          "azu generate migration AddAgeToUsers age:int32"),
        GeneratorSpec.new("data:migration", "", "Data migration for transforming rows",
          "azu generate data:migration AddDefaultRolesToUsers", aliases: ["data_migration"]),
        GeneratorSpec.new("seed", "[--env ENV]", "Seed file",
          "azu generate seed Users --env development"),
        GeneratorSpec.new("component", "[attr:type]", "Static markup component",
          "azu generate component UserCard name:string email:string"),
        GeneratorSpec.new("spark", "[attr:type] [--page]", "Typed Spark live component; --page adds a runnable demo",
          "azu generate spark Counter count:int32 --page", aliases: ["spark:component"]),
        GeneratorSpec.new("spark:scaffold", "[attr:type]", "Live database CRUD (the same as scaffold --spark)",
          "azu generate spark:scaffold Product name:string price_cents:int32"),
        GeneratorSpec.new("channel", "", "WebSocket channel served at /<name>",
          "azu generate channel Chat"),
        GeneratorSpec.new("middleware", "[--type authentication|authorization|logging|cors|rate_limiting|custom]",
          "HTTP handler; the security types deny until configured",
          "azu generate middleware ApiGuard --type authentication"),
        GeneratorSpec.new("validator", "[--record RECORD]", "Custom validator class",
          "azu generate validator EmailValidator --record User"),
        GeneratorSpec.new("mailer", "[emails]", "Azu::Mailer with a method and Jinja templates per email",
          "azu generate mailer User welcome password_reset"),
        GeneratorSpec.new("mailbox", "[addresses]", "Azu::Mailbox that processes the mail to an address, with its route (after azu mailbox:install)",
          "azu generate mailbox Support support@example.com"),
        GeneratorSpec.new("feature", "[--percentage N]", "Feature flag defined in src/initializers/features.cr",
          "azu generate feature new_checkout --percentage 10"),
        GeneratorSpec.new("policy", "[questions] [--owner COLUMN]", "Azu::Policy: who may do what with one record; no until a rule is written",
          "azu generate policy Post update destroy --owner user_id"),
        GeneratorSpec.new("mcp_tool", "[argument:type] [--read-only]", "Endpoint AI agents call as an MCP tool, behind a token",
          "azu generate mcp_tool SearchPosts query:string --read-only", aliases: ["mcp-tool"]),
        GeneratorSpec.new("agents", "", "Page where a signed-in person creates and revokes their AI agents (web projects with auth)",
          "azu generate agents", takes_name: false),
        GeneratorSpec.new("native", "", "Desktop window for macOS and Linux (azu/native; web projects): azu dev --native, azu native:build",
          "azu generate native", takes_name: false),
        GeneratorSpec.new("ai", "[field:type]", "Question to a model with a checked answer (azu/ai)",
          "azu generate ai TicketTriage severity:int32 summary:string"),
        GeneratorSpec.new("run", "[step] [step:approval]", "Durable run of several steps that can wait for a person (azu/runs)",
          "azu generate run Refund prepare confirm:approval issue"),
        GeneratorSpec.new("task", "[argument]", "Task of the app, run with azu task or from the dashboard (src/tasks)",
          "azu generate task users:seed count"),
        GeneratorSpec.new("job", "[param:type]", "JoobQ background job",
          "azu generate job EmailNotification user_id:int32 template:string"),
        GeneratorSpec.new("joobq", "[--redis URL] [--queue NAME] [--workers N] [--no-example]", "JoobQ setup: initializer, configuration, worker",
          "azu generate joobq", takes_name: false),
        GeneratorSpec.new("auth", "[--strategy session] [--social PROVIDERS]", "Sign up, sign in, sign out and a protected page (web projects)",
          "azu generate auth", aliases: ["authentication"], takes_name: false),
        GeneratorSpec.new("client", "[--output PATH] [--check]", "TypeScript client of the app's endpoints, in one file (frontend/api/client.ts)",
          "azu generate client", takes_name: false),
        GeneratorSpec.new("validate", "", "Check the Jinja templates of the project; writes nothing",
          "azu generate validate", takes_name: false),
      ]

      def self.names : Array(String)
        SPECS.flat_map(&.names)
      end

      def self.nameless : Array(String)
        SPECS.reject(&.takes_name).flat_map(&.names)
      end

      def self.find(name : String) : GeneratorSpec?
        SPECS.find(&.names.includes?(name))
      end

      # The generator part of `azu generate --help`.
      def self.help : String
        width = SPECS.max_of(&.signature.size.clamp(..40))
        String.build do |text|
          text << "Generators:\n"
          SPECS.each do |spec|
            text << "  " << spec.signature.ljust(width) << "  " << spec.summary << '\n'
            text << "  " << " " * width << "  " << spec.example << '\n'
          end
        end
      end
    end
  end
end
