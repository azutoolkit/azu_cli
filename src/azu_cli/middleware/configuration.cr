require "./base"

module AzuCLI
  module Middleware
    # Reads the CLI's configuration (the AZU_* variables, DATABASE_URL, CRYSTAL_ENV) before every command, so
    # a command sees the environment of the moment it runs.
    class Configuration < Base
      def before(command : Commands::Base, args : Array(String))
        Config.load!
      end
    end
  end
end
