require "../generate"

module AzuCLI
  module Commands
    class Generate < Base
      private def generate_mailbox : Result
        return error(MailboxInstall::NEEDS_AZU) unless AzuCLI::Mailbox.available?
        unless AzuCLI::Mailbox.installed?
          return error("This app does not take mail yet: azu mailbox:install, then azu db:migrate")
        end
        given = positional[2..]? || [] of String
        generator = Generators::Mailbox.new(@generator_name, given, Utils.project_module_name)
        write_app_files(generator)
        note("Mail to #{generator.addresses.first} goes to it: put your own address in #{AzuCLI::Mailbox::ROUTES}") if given.empty?
        success("Generated mailbox #{generator.class_name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end
    end
  end
end
