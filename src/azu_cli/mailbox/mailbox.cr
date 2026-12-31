module AzuCLI
  # Mail the app receives (azu/mailbox): what `azu mailbox:install` and `azu generate mailbox` look at in the project.
  module Mailbox
    # The file an azu that routes inbound mail installs (azu 1.39.0).
    MODULE      = "lib/azu/src/azu/mailbox/cql/router.cr"
    INITIALIZER = "src/initializers/mailbox.cr"
    ROUTES      = "src/mailboxes/routes.cr"

    # Whether the installed azu has it.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # Whether the app loads it.
    def self.installed?(dir : String = ".") : Bool
      Dir.glob(File.join(dir, "src", "**", "*.cr")).any? { |file| File.read(file).matches?(/^\s*require "azu\/mailbox\/(?:cql|ingress)"/m) }
    end
  end
end
