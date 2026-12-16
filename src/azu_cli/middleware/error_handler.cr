require "./base"

module AzuCLI
  module Middleware
    # Error handling middleware
    class ErrorHandler < Base
      def error(command : Commands::Base, error : Exception)
        # The CLI reports the error once (`CLI#failure`); this hook only adds detail for --debug.
        Logger.debug("Error type: #{error.class}")
      end
    end
  end
end
