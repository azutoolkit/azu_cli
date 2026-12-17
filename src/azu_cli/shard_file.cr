require "yaml"

module AzuCLI
  # The project's `shard.yml`, for the generators whose code needs a shard the project may not have yet.
  module ShardFile
    PATH = "shard.yml"

    def self.dependency?(name : String, path : String = PATH) : Bool
      return false unless File.exists?(path)

      dependencies = YAML.parse(File.read(path))["dependencies"]?.try(&.as_h?)
      !!dependencies.try(&.has_key?(YAML::Any.new(name)))
    rescue YAML::ParseException
      false
    end

    # Adds the dependency at the head of `dependencies:`, as text, so the comments and the order of the
    # file are kept. False when there is no `dependencies:` block to add it to (or no file).
    def self.add_dependency(name : String, github : String, version : String, path : String = PATH) : Bool
      return false unless File.exists?(path)
      return true if dependency?(name, path)

      text = File.read(path)
      return false unless text.matches?(/^dependencies:[ \t]*$/m)

      entry = "dependencies:\n  #{name}:\n    github: #{github}\n    version: #{version}\n"
      File.write(path, text.sub(/^dependencies:[ \t]*\n/m, entry))
      dependency?(name, path)
    end
  end
end
