require "../../spec_helper"

# Create test commands for plugin testing
class GeneratorPluginTestCommand < AzuCLI::Commands::Base
  def initialize(name : String = "generate")
    super(name, "Test command for generator plugin")
  end

  def execute : AzuCLI::Commands::Result
    success("Generator test executed")
  end
end

describe AzuCLI::Plugins::GeneratorPlugin do
  describe "#initialize" do
    it "sets correct plugin properties" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new

      plugin.name.should eq("generator")
      plugin.description.should eq("Code generation plugin for Azu CLI")
      plugin.version.should eq("1.0.0")
    end
  end

  describe "#before_command" do
    it "ignores non-generate commands" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new
      command = GeneratorPluginTestCommand.new("db")

      # Should not raise for non-generate commands
      plugin.before_command(command, ["migrate"])
    end

    it "raises on invalid generator type" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new
      command = GeneratorPluginTestCommand.new("generate")

      expect_raises(ArgumentError, /Invalid generator type/) do
        plugin.before_command(command, ["invalid_type"])
      end
    end

    it "raises on missing generator name" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new
      command = GeneratorPluginTestCommand.new("generate")

      expect_raises(ArgumentError, /Generator name is required/) do
        plugin.before_command(command, ["model"])
      end
    end

    it "raises on empty args" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new
      command = GeneratorPluginTestCommand.new("generate")

      expect_raises(ArgumentError, /Generator type is required/) do
        plugin.before_command(command, [] of String)
      end
    end
  end

  describe "#available_generators" do
    it "returns list of available generators" do
      plugin = AzuCLI::Plugins::GeneratorPlugin.new

      generators = plugin.available_generators

      generators.size.should be > 0
      generators.any? { |g| g.includes?("model") }.should be_true
      generators.any? { |g| g.includes?("endpoint") }.should be_true
      generators.any? { |g| g.includes?("service") }.should be_true
    end
  end
end
