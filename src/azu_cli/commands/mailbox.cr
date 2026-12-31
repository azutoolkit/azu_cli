require "./base"
require "../mailbox/mailbox"
require "../generators/mailbox_install"
require "../shard_file"
require "../utils"

module AzuCLI
  module Commands
    # Adds azu/mailbox to the project: the migration of its tables, the initializer, the routes and the settings.
    class MailboxInstall < Base
      NEEDS_AZU = "The installed azu cannot route inbound mail (#{AzuCLI::Mailbox::MODULE} is missing, azu 1.39.0 has it): update azu (`shards update azu`)"

      @force = false

      def initialize
        super("mailbox:install", "Add inbound mail (azu/mailbox) to the project: tables, initializer, routes, settings")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("-f", "--force", "Replace the initializer when it exists; the routes stay") { @force = true }
      end

      def execute : Result
        return usage_error("mailbox:install takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return Result.error(NEEDS_AZU) unless AzuCLI::Mailbox.available?
        unless File.exists?(Utils.schema_file_path)
          return Result.error("#{Utils.schema_file_path} was not found: each mail is kept in the database, so it needs a web or api project with one")
        end

        jobs = File.exists?("src/initializers/joobq.cr") && ShardFile.dependency?("joobq")
        generator = AzuCLI::Generate::MailboxInstall.new(Utils.project_module_name, jobs: jobs)
        wiring = generator.render(".", force: @force)
        (generator.files.keys + wiring.changed).each { |path| stdout.puts "wrote  #{path}" }
        advice(jobs, wiring.advice).each { |text| stdout.puts "to do  #{text}" }
        stdout.puts "Next: azu db:migrate, then azu generate mailbox Support support@example.com"
        success
      rescue ex : ArgumentError
        Result.error(ex.message.to_s)
      end

      private def advice(jobs : Bool, advice : Array(String)) : Array(String)
        advice = advice.dup
        unless jobs
          advice << "Mails are kept, but nothing processes them without jobs: azu generate joobq, shards install, then azu mailbox:install --force"
        end
        unless File.exists?("src/initializers/mail.cr")
          advice << "In production set MAIL_URL too (smtp://user:password@host:587): the app does not start without, since a mailbox may answer a mail"
        end
        if ShardFile.dependency?("mysql")
          advice << %(MySQL cuts a raw message at 64 KB: run azu storage:install, then uncomment `require "azu/mailbox/storage"` in #{AzuCLI::Mailbox::INITIALIZER})
        end
        advice
      end

      protected def help_notes : String
        <<-HELP
          Writes a migration for the two azu_inbound_* tables, #{AzuCLI::Mailbox::INITIALIZER}, which takes mails below
          /inbound, and #{AzuCLI::Mailbox::ROUTES}, which says what mailbox gets which mail. The MAILBOX_* settings join
          .env.example, and a random MAILBOX_RELAY_PASSWORD goes to the git-ignored .env and is not printed.

          In a project with JoobQ the worker processes the mails, looks for lost ones every 5 minutes and deletes finished
          ones after 30 days. In production one of the MAILBOX_* passwords, keys or topics has to be set, and MAIL_URL,
          because a mailbox may answer a mail.

          Exit codes: 0 written, 1 it is there already, or the project has no database or an older azu, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu mailbox:install", "azu generate mailbox Support support@example.com"]
      end
    end
  end
end
