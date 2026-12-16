require "../../spec_helper"

# Create a concrete implementation of Base for testing
class TestMiddleware < AzuCLI::Middleware::Base
end

# Create a test command for middleware testing
class MiddlewareTestCommand < AzuCLI::Commands::Base
  def initialize
    super("middleware_test", "Test command for middleware testing")
  end

  def execute : AzuCLI::Commands::Result
    success("Middleware test executed")
  end
end

describe AzuCLI::Middleware::Base do
  describe "#before" do
    it "can be called without error" do
      middleware = TestMiddleware.new
      command = MiddlewareTestCommand.new

      # The default implementation does nothing
      middleware.before(command, ["arg1", "arg2"]).should be_nil
    end
  end
end
