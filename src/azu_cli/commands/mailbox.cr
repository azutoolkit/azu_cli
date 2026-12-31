require "./base"
require "../mailbox/mailbox"
require "../generators/mailbox_install"
require "../shard_file"
require "../utils"
require "./verify"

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

    # What the commands that ask the app about its mail share.
    abstract class MailboxCommand < Base
      property runner : AzuCLI::Mailbox::Runner = Verify::DEFAULT_RUNNER

      def native_json? : Bool
        true
      end

      # A result when the command cannot run here.
      protected def refusal : Result?
        argument_error.try { |message| return usage_error(message) }
        return Result.error(MailboxInstall::NEEDS_AZU) unless AzuCLI::Mailbox.available?
        return Result.error("#{name} needs azu 1.39.1 or later: update azu (`shards update azu`)") unless AzuCLI::Mailbox.reports?
        Result.error("This app does not load azu/mailbox: azu mailbox:install adds it") unless AzuCLI::Mailbox.installed?
      end

      protected def argument_error : String?
        "#{name} takes no arguments (got #{positional.join(" ")})" unless positional.empty?
      end

      protected def ask(request) : JSON::Any
        AzuCLI::Mailbox.call("./src/#{Utils.project_name}.cr", request, runner)
      end

      def execute : Result
        refusal || run
      rescue ex : AzuCLI::Mailbox::Error
        Result.error(ex.message || "the mailbox did not answer")
      end

      protected abstract def run : Result
    end

    # Which mailbox takes what.
    class MailboxRoutes < MailboxCommand
      def initialize
        super("mailbox:routes", "List which mailbox takes which mail, in order")
      end

      protected def run : Result
        answer = ask({action: "routes"})
        if json?
          stdout.puts({v: 1, routes: answer["routes"], queued: answer["queued"]}.to_json)
        else
          print(answer["routes"].as_a, answer["queued"].as_bool)
        end
        success
      end

      private def print(routes : Array(JSON::Any), queued : Bool) : Nil
        width = routes.max_of?(&.["takes"].as_s.size) || 0
        routes.each_with_index(1) { |route, index| stdout.puts "#{index}  #{route["takes"].as_s.ljust(width)}  #{route["mailbox"].as_s}" }
        stdout.puts "No routes: azu generate mailbox Support support@example.com adds one" if routes.empty?
        stdout.puts "Nothing processes new mails without jobs: azu generate joobq, then azu mailbox:install --force" unless queued
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started). The first route that fits takes a mail. It
          prints what kind of rule each route has, not the address or the pattern: those are in #{AzuCLI::Mailbox::ROUTES}.

          With --json stdout is one document: {v, routes: [{takes, mailbox}], queued}. queued is false when no job
          processes new mails.

          Exit codes: 0 done, 1 the app does not load azu/mailbox or could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu mailbox:routes", "azu mailbox:routes --json"]
      end
    end

    # How many mails came, and the newest.
    class MailboxList < MailboxCommand
      def initialize
        super("mailbox:list", "Count the mails the app received and list the newest")
      end

      protected def run : Result
        mails = ask({action: "list"})["mails"]
        if json?
          stdout.puts({v: 1, mails: mails}.to_json)
        else
          AzuCLI::Mailbox.lines(mails).each { |line| stdout.puts line }
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started) and reads its database: how many mails have
          each status, and the 50 newest with id, time (UTC), provider, status, size and mailbox. No address, subject
          or text.

          With --json stdout is one document: {v, mails: {counts, late, recent: [{id, at, provider, status, mailbox,
          bytes}]}}. late counts mails that wait for more than 5 minutes.

          Exit codes: 0 done, 1 the app does not load azu/mailbox or could not be loaded, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu mailbox:list", "azu mailbox:list --json"]
      end
    end

    # Has the app process a mail from a file.
    class MailboxDeliver < MailboxCommand
      @to : String? = nil
      @yes = false

      def initialize
        super("mailbox:deliver", "Give the app a mail from a file and have its mailbox process it now")
      end

      def usage_arguments : String
        "<file.eml>"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--to ADDRESS", "The address it was sent to (default: the ones in its headers)") do |value|
          raise ArgumentError.new("--to must be an address") if value.blank?
          @to = value
        end
        parser.on("--yes", "Do not ask when the app really sends mail or runs in production") { @yes = true }
      end

      protected def argument_error : String?
        return "mailbox:deliver takes one file with a mail (got #{positional.size})" unless positional.size == 1
        path = positional.first
        "#{path} is not a file that can be read" unless File.file?(path) && File::Info.readable?(path)
      end

      protected def run : Result
        answer = deliver(@yes)
        if doubt = answer["confirm"]?.try(&.as_s?)
          confirmation("Its mailbox runs your code and may answer the mail, and #{doubt}. Go on?", false, "--yes").try { |result| return result }
          answer = deliver(true)
        end
        report(answer["mail"])
      end

      private def deliver(yes : Bool) : JSON::Any
        ask({action: "deliver", path: File.expand_path(positional.first), to: @to, yes: yes})
      end

      private def report(mail : JSON::Any) : Result
        stdout.puts({v: 1, mail: mail}.to_json) if json?
        status, mailbox = mail["status"].as_s, mail["mailbox"].as_s?
        problem = problem(mail, status, mailbox)
        return Result.error("Mail #{mail["id"]}: #{problem}") if problem
        stdout.puts "Mail #{mail["id"]}: #{status}, by #{mailbox}" unless json?
        success
      end

      private def problem(mail : JSON::Any, status : String, mailbox : String?) : String?
        unless mail["processed"].as_bool
          return "it is being processed by another process" if status == "processing"
          return "the same mail came before and is #{status}, so it was not processed again. Change the file to try another"
        end
        return unless status == "failed"
        return "no route takes it. See azu mailbox:routes, or name another address with --to" unless mailbox
        "#{mailbox} failed: #{mail["error"].as_s?}"
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started), keeps the mail in its database and has the
          mailbox its routes name process it, as if a mail provider had handed it over. This runs the app's own code, and
          a mailbox may answer the mail: when the app really sends mail, or runs in production, it asks first or needs
          --yes. No worker is needed, and none takes the mail. A failed mail is tried again; any other one only once.

          With --json stdout is one document: {v, mail: {id, status, mailbox, processed, duplicate, error}}.

          Exit codes: 0 delivered or bounced, 1 the mailbox failed, no route takes it, it was processed before, or the app
          could not be loaded, 2 invalid usage or no --yes without a terminal.
          HELP
      end

      def examples : Array(String)
        ["azu mailbox:deliver mail.eml", "azu mailbox:deliver mail.eml --to support@example.com --json"]
      end
    end

    # Deletes finished mails.
    class MailboxIncinerate < MailboxCommand
      @older_than : Int32? = nil
      @yes = false
      @dry_run = false

      def initialize
        super("mailbox:incinerate", "Delete received mails that are finished and old")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--older-than DAYS", "Only mails that came before this (default: the app's config.mailbox.keep_for, 30 days)") do |value|
          days = value.to_i?
          raise ArgumentError.new("--older-than must be a number of days from 1 to 3650 (got #{value})") unless days && 1 <= days <= 3650
          @older_than = days
        end
        parser.on("--yes", "Delete without asking") { @yes = true }
        parser.on("--dry-run", "Count the mails, delete nothing") { @dry_run = true }
      end

      protected def run : Result
        age = @older_than.try { |days| "#{days} days" } || "config.mailbox.keep_for (30 days unless the app changes it)"
        confirmation("Delete the mails that are delivered, bounced or failed and older than #{age}?", @yes || @dry_run, "--yes").try { |result| return result }
        mails = ask({action: "incinerate", older_than_days: @older_than, dry_run: @dry_run})["mails"].as_i64
        if json?
          stdout.puts({v: 1, dry_run: @dry_run, mails: mails}.to_json)
        else
          stdout.puts "#{@dry_run ? "Would delete" : "Deleted"} #{AzuCLI::Mailbox.count(mails)}"
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started) and deletes the mails that are delivered,
          bounced or failed, with their raw messages. Mails that wait stay. Without a terminal it needs --yes. In an app
          with jobs, the worker does the same once a day.

          With --json stdout is one document: {v, dry_run, mails}.

          Exit codes: 0 done, 1 the app does not load azu/mailbox or could not be loaded, 2 invalid usage or no --yes
          without a terminal.
          HELP
      end

      def examples : Array(String)
        ["azu mailbox:incinerate --dry-run", "azu mailbox:incinerate --older-than 7 --yes"]
      end
    end
  end
end
