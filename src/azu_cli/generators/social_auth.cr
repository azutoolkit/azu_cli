require "file_utils"
require "./model"

module AzuCLI
  module Generate
    # Social sign-in for a project that has (or is getting) `azu generate auth`: `--social github,google`.
    # The OAuth work is Authly's (signed state, PKCE, verified ID tokens, the flow bound to its browser);
    # what is written here is the wiring: which providers, which user an identity signs in as, and the session.
    #
    #   Blog::Social::StartEndpoint     GET /auth/:provider            sends the browser to the provider
    #   Blog::Social::CallbackEndpoint  GET /auth/:provider/callback   signs the user in
    #   Blog::SocialAuth                identity -> user, and the sign-in itself
    #   Identity                        (provider, uid) of a user, unique
    class SocialAuth
      # name => {label, Authly class}. Apple is left out: it answers with a cross-site POST, which the
      # CSRF handler and a SameSite session cookie both refuse.
      PROVIDERS = {
        "github"    => {"GitHub", "Authly::Social::GitHub"},
        "google"    => {"Google", "Authly::Social::Google"},
        "microsoft" => {"Microsoft", "Authly::Social::Microsoft"},
        "discord"   => {"Discord", "Authly::Social::Discord"},
      }
      # The Authly release line whose social sign-in verifies ID tokens and binds the flow to its browser.
      AUTHLY_VERSION      = "~> 2.0"
      IDENTITY_ATTRIBUTES = {"user_id" => "int64", "provider" => "string", "uid" => "string", "provider_uid" => "string:unique"}
      SERVICE             = "src/services/social_auth.cr"
      SIGN_IN_PAGE_ANCHOR = %(<p class="text-center text-sm text-base-content/70">New here?)

      getter providers : Array(String)
      getter app_module : String
      getter app_dir : String

      def self.parse(value : String) : Array(String)
        value.split(',').map(&.strip.downcase).reject(&.empty?).uniq!
      end

      def initialize(@providers : Array(String), @app_module : String)
        raise ArgumentError.new("--social needs at least one provider: #{PROVIDERS.keys.join(", ")}") if @providers.empty?
        unknown = @providers - PROVIDERS.keys
        unless unknown.empty?
          raise ArgumentError.new("Unknown social provider#{unknown.size > 1 ? "s" : ""} #{unknown.map(&.inspect).join(", ")}. Choose from: #{PROVIDERS.keys.join(", ")}.")
        end
        raise ArgumentError.new("Invalid module name '#{@app_module}'") unless @app_module.matches?(/\A[A-Z][A-Za-z0-9_]*(::[A-Z][A-Za-z0-9_]*)*\z/)
        @app_dir = @app_module.underscore
      end

      # Why it cannot be generated into `root`, if it cannot.
      def self.conflict(root : String = ".") : String?
        existing = [SERVICE, "src/models/identity.cr", "src/endpoints/social"]
          .select { |path| File.exists?(File.join(root, path)) }
        existing.concat(Dir.glob(File.join(root, AzuCLI::Config::Paths::MIGRATIONS, "*_create_identities.cr")).map(&.sub("#{root}/", "")))
        "Social sign-in would overwrite or duplicate: #{existing.join(", ")}. Remove them first." unless existing.empty?
      end

      # path => content
      def files : Hash(String, String)
        {
          SERVICE                                     => service,
          "src/requests/social/start_request.cr"      => request("Start"),
          "src/requests/social/callback_request.cr"   => request("Callback"),
          "src/endpoints/social/start_endpoint.cr"    => start_endpoint,
          "src/endpoints/social/callback_endpoint.cr" => callback_endpoint,
        }
      end

      # Writes the files, the Identity model with its migration, and the project wiring (the dependency,
      # the environment files, the buttons on the sign-in page). Returns what it wrote or changed.
      def render(directory : String) : Array(String)
        written = files.map do |path, content|
          target = File.join(directory, path)
          FileUtils.mkdir_p(File.dirname(target))
          File.write(target, content)
          path
        end
        Model.new("Identity", IDENTITY_ATTRIBUTES).render(File.join(directory, "src", "models"), force: false, interactive: false, list: false, color: false)
        written << "src/models/identity.cr"
        written << "shard.yml" if add_dependency(File.join(directory, "shard.yml"))
        written << ".env.example" if document_settings(File.join(directory, ".env.example"))
        written << ".env" if add_secret(File.join(directory, ".env"))
        page = "public/templates/#{@app_dir}/sessions/new_page.jinja"
        written << page if add_buttons(File.join(directory, page))
        written
      end

      def variables(provider : String) : {String, String}
        {"#{provider.upcase}_CLIENT_ID", "#{provider.upcase}_CLIENT_SECRET"}
      end

      private def add_dependency(path : String) : Bool
        return false unless File.exists?(path)
        shard = File.read(path)
        return false if shard.matches?(/^  authly:/m) || !shard.matches?(/^dependencies:\n/m)
        File.write(path, shard.sub(/^dependencies:\n/m, "dependencies:\n  # Social sign-in (azu generate auth --social)\n  authly:\n    github: azutoolkit/authly\n    version: #{AUTHLY_VERSION}\n\n"))
        true
      end

      private def document_settings(path : String) : Bool
        return false unless File.exists?(path)
        example = File.read(path)
        return false if example.includes?("SOCIAL_AUTH_SECRET=")
        lines = ["", "# Social sign-in (azu generate auth --social). A provider is on once its id and secret are set.",
                 "# The address providers send the browser back to is APP_URL/auth/<provider>/callback",
                 "APP_URL=http://localhost:#{AzuCLI::Config::Ports::DEV_SERVER}",
                 "# Required in production, random per process otherwise. Generate with: openssl rand -hex 32",
                 "SOCIAL_AUTH_SECRET="]
        @providers.each { |provider| variables(provider).each { |name| lines << "#{name}=" } }
        File.write(path, example.rstrip + "\n" + lines.join("\n") + "\n")
        true
      end

      # .env holds no empty values (an empty value replaces a default): only the generated secret goes in.
      private def add_secret(path : String) : Bool
        return false unless File.exists?(path)
        env = File.read(path)
        return false if env.matches?(/^SOCIAL_AUTH_SECRET=/m)
        File.write(path, env.rstrip + "\nSOCIAL_AUTH_SECRET=#{Random::Secure.hex(32)}\n")
        true
      end

      private def add_buttons(path : String) : Bool
        return false unless File.exists?(path)
        page = File.read(path)
        return false if page.includes?("/auth/") || !page.includes?(SIGN_IN_PAGE_ANCHOR)
        File.write(path, page.sub(SIGN_IN_PAGE_ANCHOR, "#{buttons}\n    #{SIGN_IN_PAGE_ANCHOR}"))
        true
      end

      def buttons : String
        links = @providers.map do |provider|
          %(      <a class="btn btn-outline w-full" href="/auth/#{provider}">Continue with #{PROVIDERS[provider][0]}</a>)
        end
        %(<div class="divider text-xs text-base-content/60">or</div>\n    <div class="space-y-3">\n#{links.join("\n")}\n    </div>)
      end

      private def registrations : String
        @providers.map do |provider|
          id, secret = variables(provider)
          <<-CRYSTAL
              if (id = ENV["#{id}"]?.presence) && (secret = ENV["#{secret}"]?.presence)
                config.register_social_provider(
                  #{PROVIDERS[provider][1]}.new(client_id: id, client_secret: secret, redirect_uri: #{@app_module}::SocialAuth.callback_url("#{provider}"))
                )
              end
            CRYSTAL
        end.join("\n")
      end

      private def configuration : String
        <<-CRYSTAL
          Authly.configure do |config|
            # Signs the state that travels through the provider. Outside production it is random per process,
            # so a sign-in started before a restart fails; production refuses to boot without SOCIAL_AUTH_SECRET.
            # The state is kept in memory: behind several processes give Authly a shared `state_store`.
            config.secret_key = Azu::Env.secret("SOCIAL_AUTH_SECRET")

          #{registrations}

            config.social_owner_resolver = ->(profile : Authly::SocialProfile) : String? { #{@app_module}::SocialAuth.subject(profile) }
            config.on_social_authenticated = ->(context : HTTP::Server::Context, _profile : Authly::SocialProfile, subject : String, _token : Authly::AccessToken?) : Nil {
              #{@app_module}::SocialAuth.sign_in(context, subject)
            }
          end
          CRYSTAL
      end

      private def service : String
        labels = @providers.map { |provider| %("#{provider}" => "#{PROVIDERS[provider][0]}") }.join(", ")
        <<-CRYSTAL
          # Written by `azu generate auth --social`.
          require "authly"
          require "crypto/bcrypt/password"

          module #{@app_module}
            # Sign-in through #{@providers.map { |provider| PROVIDERS[provider][0] }.join(", ")}. Authly runs the OAuth flow (configured at the end of this file);
            # this module decides which user an identity signs in as. A provider is on once its client id and
            # secret are in the environment.
            module SocialAuth
              LABELS = {#{labels}}

              # Where a provider sends the browser back to. Register this address with the provider.
              def self.callback_url(provider : String) : String
                "\#{ENV.fetch("APP_URL", "http://localhost:#{AzuCLI::Config::Ports::DEV_SERVER}").rstrip('/')}/auth/\#{provider}/callback"
              end

              # What Authly is told when no user matches: `sign_in` turns it into a message on the sign-in page.
              NO_ACCOUNT = "none"

              # The user id of an identity, as Authly's subject.
              #
              # - An identity seen before signs in as the user it belongs to.
              # - A new identity with a verified email nobody has makes a new user.
              # - A new identity whose email belongs to a user does NOT sign in as that user: whoever controls the
              #   address at the provider would own the account. Link identities from a signed-in page instead.
              def self.subject(profile : Authly::SocialProfile) : String
                key = "\#{profile.provider}:\#{profile.uid}"
                if identity = Identity.find_by(provider_uid: key)
                  return identity.user_id.to_s
                end

                email = profile.email.try(&.strip.downcase).presence
                return NO_ACCOUNT unless email && profile.email_verified? && User.find_by(email: email).nil?

                # No password signs this user in: the digest is of a value nobody has.
                user = User.new(email: email, password_digest: Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s)
                user.save!
                user_id = user.id || return NO_ACCOUNT
                Identity.new(user_id: user_id, provider: profile.provider, uid: profile.uid, provider_uid: key).save!
                user_id.to_s
              rescue ex
                Log.error(exception: ex) { "social sign-in: could not resolve the user" }
                NO_ACCOUNT
              end

              def self.sign_in(context : HTTP::Server::Context, subject : String) : Nil
                if user_id = subject.to_i64?
                  Session.session.current_session.user_id = user_id
                  Session.session.regenerate_id # a new session id, so a planted one is worthless (session fixation)
                  continue_to(context, "/account")
                else
                  Session.session.flash["error"] = "No account matches that sign-in. Sign up, or sign in with your password."
                  continue_to(context, "/login")
                end
              end

              # A page, not a redirect: the provider sent the browser here from another site, and a browser does
              # not send the SameSite=Strict session cookie this response sets along a redirect that follows.
              private def self.continue_to(context : HTTP::Server::Context, path : String) : Nil
                response = context.response
                response.status_code = 200
                response.content_type = "text/html; charset=utf-8"
                response.headers["Cache-Control"] = "no-store"
                response.print %(<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=\#{path}"><title>Signing in</title><a href="\#{path}">Continue</a>)
              end
            end
          end

          #{configuration}

          CRYSTAL
      end

      private def request(action : String) : String
        <<-CRYSTAL
          module #{@app_module}
            struct Social::#{action}Request
              include Azu::Request
            end
          end

          CRYSTAL
      end

      private def start_endpoint : String
        <<-CRYSTAL
          module #{@app_module}
            struct Social::StartEndpoint
              include Azu::Endpoint(Social::StartRequest, Azu::Response::Empty)

              get "/auth/:provider"

              # Sends the browser to the provider. Authly answers with the redirect itself.
              def call : Azu::Response::Empty
                provider = params["provider"]
                unless Authly.config.social_providers.has_key?(provider)
                  label = SocialAuth::LABELS[provider]? || "That"
                  Session.session.flash["error"] = "\#{label} sign-in is not set up"
                  return redirect to: "/login", status: 303
                end

                Authly::SocialAuthHandler.handle_start(context, provider)
                Azu::Response::Empty.new
              end
            end
          end

          CRYSTAL
      end

      private def callback_endpoint : String
        <<-CRYSTAL
          module #{@app_module}
            struct Social::CallbackEndpoint
              include Azu::Endpoint(Social::CallbackRequest, Azu::Response::Empty)

              get "/auth/:provider/callback"

              # Authly checks the state, the browser the flow started in and the provider's answer, then calls
              # `SocialAuth.subject` and `SocialAuth.sign_in` (src/services/social_auth.cr). A flow it refuses
              # gets its JSON error.
              def call : Azu::Response::Empty
                Authly::SocialAuthHandler.handle_callback(context, params["provider"])
                Azu::Response::Empty.new
              end
            end
          end

          CRYSTAL
      end
    end
  end
end
