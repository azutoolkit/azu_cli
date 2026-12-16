require "../base"
require "../../generators/session"

module AzuCLI
  module Commands
    module Session
      # Setup session support
      class Setup < Base
        property backend : String = "cookie"
        property force : Bool = false

        def initialize
          super("session:setup", "Setup session management for the application")
        end

        def declares_options? : Bool
          true
        end

        protected def options(parser : OptionParser) : Nil
          parser.on("-b TYPE", "--backend TYPE", "cookie (default), redis or memory") { |value| @backend = value }
          parser.on("-f", "--force", "Replace an existing src/initializers/session.cr") { @force = true }
          parser.on("-y", "--yes", "Same as --force") { @force = true }
        end

        def execute : Result
          return usage_error("session:setup takes no arguments (got #{positional.join(" ")})") unless positional.empty?

          generator = begin
            AzuCLI::Generate::Session.new(project: AzuCLI::Generate::Session.project_name, backend: @backend)
          rescue ex : ArgumentError
            return usage_error(ex.message.to_s)
          end
          if conflict = AzuCLI::Generate::Session.conflict(".", @force)
            return error(conflict)
          end

          Logger.info("Setting up #{@backend} sessions...")
          generator.render(".", force: @force, interactive: false, list: false, color: true)

          Logger.info("Next steps:")
          Logger.info("1. Run 'shards install'")
          Logger.info("2. SESSION_SECRET is in .env for development; set it in the environment in production")
          Logger.info("3. Set REDIS_URL (default redis://localhost:6379)") if @backend == "redis"
          success("Session setup completed")
        end

        protected def help_notes : String
          <<-HELP
          Writes src/initializers/session.cr (a typed UserSession and its store), mounts the session handler
          after Azu::Handler::RequestId in src/<project>.cr and puts a random SESSION_SECRET in .env.

          --force never replaces an initializer that looks like azu generate auth's, nor when auth's endpoints
          or throttle exist.

          Exit codes: 0 done, 1 refused (the initializer exists, authentication is generated, no place for the
          handler), 2 invalid usage.
          HELP
        end

        def examples : Array(String)
          ["azu session:setup", "azu session:setup --backend redis"]
        end
      end
    end
  end
end
