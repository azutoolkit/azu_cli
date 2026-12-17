require "../../spec_helper"

private class ConfigTestCommand < AzuCLI::Commands::Base
  def initialize(name : String = "config_test")
    super(name, "Test command for configuration middleware")
  end

  def execute : AzuCLI::Commands::Result
    success("Config test executed")
  end
end

private def with_env(name : String, value : String?, &)
  before = ENV[name]?
  value ? (ENV[name] = value) : ENV.delete(name)
  yield
ensure
  before ? (ENV[name] = before) : ENV.delete(name)
end

describe AzuCLI::Middleware::Configuration do
  it "reads the environment again before each command" do
    middleware = AzuCLI::Middleware::Configuration.new
    host = AzuCLI::Config.instance.dev_server_host
    begin
      with_env("AZU_HOST", "first.example") do
        middleware.before(ConfigTestCommand.new, [] of String)
        AzuCLI::Config.instance.dev_server_host.should eq("first.example")
      end
      with_env("AZU_HOST", "second.example") do
        middleware.before(ConfigTestCommand.new("serve"), [] of String)
        AzuCLI::Config.instance.dev_server_host.should eq("second.example")
      end
    ensure
      AzuCLI::Config.instance.dev_server_host = host
    end
  end
end
