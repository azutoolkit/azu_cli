module AzuCLI
  module Generate
    # `azu generate feature new_checkout [--percentage 10]`: a feature flag (azu's `require "azu/features"`).
    # The first one writes `src/initializers/features.cr`; later ones add a line to it.
    class Feature
      INITIALIZER = "src/initializers/features.cr"
      NAME        = /\A[a-z][a-z0-9_]{0,62}\z/

      getter name : String
      getter percentage : Int32?

      def initialize(name : String, @percentage : Int32? = nil)
        @name = name.underscore
        raise ArgumentError.new("#{name.inspect} is not a feature name: lower case letters, digits and underscores, starting with a letter") unless @name.matches?(NAME)
        if percentage = @percentage
          raise ArgumentError.new("A rollout percentage is 0 to 100, not #{percentage}") unless (0..100).includes?(percentage)
        end
      end

      def definition : String
        percentage ? "Azu::Features.define :#{name}, percentage: #{percentage}" : "Azu::Features.define :#{name}"
      end

      # The variable that overrides the flag.
      def variable : String
        "FEATURE_#{name.upcase}"
      end

      # Adds the definition below *output_dir* and returns the initializer's path. Refuses a flag that is
      # already defined there.
      def render(output_dir : String) : String
        path = File.join(output_dir, INITIALIZER)
        if File.exists?(path)
          source = File.read(path)
          raise ArgumentError.new("#{name} is already defined in #{INITIALIZER}") if source.matches?(/define\s*\(?\s*:#{name}\b/)
          File.write(path, source.rstrip + "\n" + definition + "\n")
        else
          Dir.mkdir_p(File.dirname(path))
          File.write(path, header + definition + "\n")
        end
        INITIALIZER
      end

      private def header : String
        <<-CRYSTAL
          # Feature flags. A flag is off until it is turned on:
          #
          #   Azu::Features.enable(:name)              # for everyone
          #   Azu::Features.enable(:name, for: 42)     # for one account
          #   Azu::Features.rollout(:name, 10)         # for 10% of the accounts asked about
          #   FEATURE_NAME=true                        # in the environment, whatever was switched
          #
          # Ask with `Azu::Features.active?(:name, for: id)`, `require_feature :name` on an endpoint, or
          # `{% if feature("name") %}` in a template. With several nodes, keep the switches in Redis:
          #
          #   Azu::CONFIG.features.store = Azu::Features::Store::Redis.new
          require "azu/features"


          CRYSTAL
      end
    end
  end
end
