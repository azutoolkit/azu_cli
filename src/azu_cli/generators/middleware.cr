require "ecr"
require "teeplate"
require "./resource"

module AzuCLI
  module Generate
    # Writes one `HTTP::Handler` to `src/middleware/<name>_middleware.cr`. Each type is a template of
    # its own under `templates/middleware/types/`; `scripts/check_generators.sh` compiles and mounts every one.
    class Middleware < Teeplate::FileTree
      directory "#{__DIR__}/../templates/middleware/tree"

      OUTPUT_DIR = "./src/middleware"
      TYPES      = %w(authentication authorization logging cors rate_limiting custom)
      NAME       = /\A[A-Z][A-Za-z0-9]*\z/
      # A path prefix as it is written into a string literal of the generated file.
      PATH = /\A\/[A-Za-z0-9_\-\.\/]*\z/

      DEFAULT_PUBLIC_PATHS = {
        "authentication" => ["/health"],
        "authorization"  => ["/health"],
        "logging"        => ["/health", "/assets"],
        "rate_limiting"  => ["/health"],
        "custom"         => ["/health"],
      }

      getter name : String
      getter middleware_type : String
      getter public_paths : Array(String)
      getter snake_case_name : String

      # Why these arguments cannot become a middleware, or nil.
      def self.problem(name : String, type : String, paths : Array(String) = [] of String) : String?
        unless name.matches?(NAME)
          return "Middleware name '#{name}' is not a CamelCase name (letters and digits, starting with a capital): it becomes a class name"
        end
        return "Middleware name '#{name}' leaves nothing before the Middleware suffix" if name == "Middleware"
        return "Unknown middleware type '#{type}'. Types: #{TYPES.join(", ")}" unless TYPES.includes?(type)
        if bad = paths.find { |path| !path.matches?(PATH) }
          return "'#{bad}' is not a path the middleware can skip: start it with / and use letters, digits, - _ . and /"
        end
        nil
      end

      def initialize(@name : String, @middleware_type : String = "authentication", public_paths : Array(String) = [] of String)
        if message = Middleware.problem(@name, @middleware_type, public_paths)
          raise ArgumentError.new(message)
        end
        @snake_case_name = @name.rchop("Middleware").underscore
        @public_paths = public_paths.empty? ? DEFAULT_PUBLIC_PATHS.fetch(@middleware_type, [] of String) : public_paths
      end

      # "RateLimit" and "RateLimitMiddleware" both give RateLimitMiddleware.
      def class_name : String
        @name.rchop("Middleware") + "Middleware"
      end

      def file_name : String
        "#{snake_case_name}_middleware.cr"
      end

      # The environment variable the authentication type reads its token from.
      def token_variable : String
        "#{snake_case_name.upcase}_TOKEN"
      end

      # The environment variable the cors type reads its origins from.
      def origins_variable : String
        "#{snake_case_name.upcase}_ORIGINS"
      end

      def paths_literal : String
        @public_paths.inspect
      end

      def public_paths_method : String
        String.build { |io| ECR.embed("#{__DIR__}/../templates/middleware/types/_paths.ecr", io) }
      end

      def content : String
        String.build do |io|
          case @middleware_type
          when "authentication" then ECR.embed("#{__DIR__}/../templates/middleware/types/authentication.ecr", io)
          when "authorization"  then ECR.embed("#{__DIR__}/../templates/middleware/types/authorization.ecr", io)
          when "logging"        then ECR.embed("#{__DIR__}/../templates/middleware/types/logging.ecr", io)
          when "cors"           then ECR.embed("#{__DIR__}/../templates/middleware/types/cors.ecr", io)
          when "rate_limiting"  then ECR.embed("#{__DIR__}/../templates/middleware/types/rate_limiting.ecr", io)
          else                       ECR.embed("#{__DIR__}/../templates/middleware/types/custom.ecr", io)
          end
        end
      end

      # What to do next: the generator does not mount the handler.
      def next_step : String
        "Mount it: add #{class_name}.new to `handlers` in the app file (order matters: before the handlers it should guard)"
      end
    end
  end
end
