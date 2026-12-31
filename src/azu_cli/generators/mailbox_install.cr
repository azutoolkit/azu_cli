require "./app_wiring"
require "./migration"
require "../mailbox/mailbox"

module AzuCLI
  module Generate
    # `azu mailbox:install`: mail the app receives (azu's `require "azu/mailbox/ingress"`).
    #
    #   src/db/migrations/<version>_create_azu_mailbox.cr
    #   src/initializers/mailbox.cr
    #   src/mailboxes/routes.cr        (once)
    class MailboxInstall < AppFiles
      MIGRATION = "create_azu_mailbox"
      SETTINGS  = <<-ENV
        # Who may hand the app a mail (azu/mailbox, below /inbound). An address whose variable is empty answers 404; production
        # needs one of them. The passwords are yours to make up, 20 characters or more: openssl rand -hex 24
        MAILBOX_RELAY_PASSWORD=
        MAILBOX_POSTMARK_PASSWORD=
        MAILBOX_SENDGRID_PASSWORD=
        MAILBOX_MAILGUN_SIGNING_KEY=
        # Amazon SES: the ARN of the SNS topic, and the bucket when the receipt rule keeps mails in one.
        MAILBOX_SES_TOPIC=
        MAILBOX_SES_BUCKET=

        ENV
      # A mailbox can answer a mail, so azu/mailbox loads azu/mail, which refuses to start in production without a transport.
      MAIL_SETTING = <<-ENV
        # Where mail the app sends goes: smtp://user:password@host:587. Production needs it to receive mail too.
        MAIL_URL=

        ENV
      WORKER = <<-CRYSTAL
        # Queues inbound mails again whose job got lost, and deletes finished ones 30 days after they came
        # (`Azu::CONFIG.mailbox.keep_for`). Here and not in an initializer: a schedule starts in every process that loads it.
        JoobQ.configure do
          scheduler do
            every 5.minutes, Azu::Mailbox::SweepJob
            every 1.day, Azu::Mailbox::IncinerationJob
          end
        end


        CRYSTAL

      # *jobs*: the project has JoobQ, so its worker processes the mails.
      def initialize(app_module : String, @jobs : Bool, @schema : String = Utils.schema_name, @root : String = ".")
        super(app_module)
      end

      getter files : Hash(String, String) do
        files = {AzuCLI::Mailbox::INITIALIZER => initializer_source}
        if Dir.glob(File.join(@root, Migration::OUTPUT_DIR, "*_#{MIGRATION}.cr")).empty?
          version = Migration.next_version
          files["#{Migration::OUTPUT_DIR.lchop("./")}/#{version}_#{MIGRATION}.cr"] = migration_source(version)
        end
        files
      end

      protected def wire(wiring : AppWiring) : Nil
        wiring.file(AzuCLI::Mailbox::ROUTES, routes_source)
        wiring.require_directory("mailboxes", before: %w[components middleware channels responses pages endpoints])
        wiring.document_setting("MAIL_URL", MAIL_SETTING)
        wiring.document_setting("MAILBOX_RELAY_PASSWORD", SETTINGS)
        wiring.secret("MAILBOX_RELAY_PASSWORD")
        wiring.worker(WORKER, marker: "Azu::Mailbox::SweepJob") if @jobs
      end

      def initializer_source : String
        source = <<-CRYSTAL
          # Mail people send to the app (azu/mailbox): each one is kept in the database once, then goes to the mailbox that
          # src/mailboxes/routes.cr names. See docs/how-to/mail/receive-mail.md in azu for what to set up at your mail provider.
          require "azu/mailbox/ingress"
          # Raw messages in the app's file storage instead of the database (after `azu storage:install`):
          # require "azu/mailbox/storage"

          # The schema that has the azu_inbound_* tables.
          Azu::Mailbox.bind(#{@schema})

          # Takes mails at /inbound/relay, /inbound/postmark, /inbound/sendgrid, /inbound/mailgun/mime and /inbound/ses. Each is
          # there only when its MAILBOX_* variable is set (.env.example lists them).
          Azu::App.default.routes { mount Azu::Mailbox.app, at: "/inbound" }

          CRYSTAL
        @jobs ? source + jobs_source : source
      end

      private def jobs_source : String
        <<-CRYSTAL

          # The worker (src/worker.cr, `azu jobs:worker`) processes the mails.
          require "./joobq"
          require "azu/joobq"
          require "azu/mailbox/joobq"
          JoobQ::QueueFactory.register_job_type(Azu::Mailbox::RoutingJob)
          JoobQ.config.queue_configs[Azu::CONFIG.mailbox.queue] = {job_class_name: "Azu::Mailbox::RoutingJob", workers: 2, throttle: nil}

          CRYSTAL
      end

      def routes_source : String
        <<-'CRYSTAL'
          # Which mailbox takes a mail: the first route that fits. `azu generate mailbox Support support@example.com` adds one.
          #
          #   route "support@example.com", to: SupportMailbox   # a whole address
          #   route /^support\+\w+@/, to: SupportMailbox        # the address in lower case
          #   route :all, to: CatchAllMailbox                   # every mail, so put it last
          #
          # A mail that no route takes fails. The Mailbox tab of /dev-dashboard shows it.
          Azu::Mailbox.routing do
          end

          CRYSTAL
      end

      # The migration of azu's docs/reference/api/mailbox.md.
      def migration_source(version : String) : String
        <<-CRYSTAL
          # The tables of azu/mailbox: a row for each mail, and its raw message apart from it.
          class CreateAzuMailbox < CQL::Migration(#{version}_i64)
            def change
              create_table :azu_inbound_emails do
                primary :id, Int64, auto_increment: true
                varchar :checksum, size: 64
                varchar :status, size: 16
                varchar :provider, size: 32
                varchar :recipient, size: 254, null: true
                varchar :mailbox, size: 255, null: true
                bigint :byte_size
                timestamp :created_at
                timestamp :updated_at
                index :checksum, unique: true
                index [:status, :created_at], name: "idx_azu_inbound_emails_status"
              end

              create_table :azu_inbound_email_sources do
                primary :id, Int64, auto_increment: true
                bigint :inbound_email_id
                blob :content
                foreign_key :inbound_email_id, references: :azu_inbound_emails
                index :inbound_email_id, unique: true
              end
            end
          end

          CRYSTAL
      end
    end
  end
end
