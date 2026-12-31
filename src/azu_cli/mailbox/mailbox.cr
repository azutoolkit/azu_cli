require "json"
require "../scratch_file"

module AzuCLI
  # Mail the app receives (azu/mailbox): what `azu mailbox:install` and `azu generate mailbox` look at in the project, and
  # the script `mailbox:routes`, `list`, `deliver` and `incinerate` ask the app with. It compiles and loads the application
  # (its server is not started) and writes one JSON document. No address, subject or text of a mail is in it.
  module Mailbox
    # The file an azu that routes inbound mail installs (azu 1.39.0).
    MODULE = "lib/azu/src/azu/mailbox/cql/router.cr"
    # Where azu says what its tables hold (azu 1.39.1).
    REPORTS     = "lib/azu/src/azu/instrumentation.cr"
    INITIALIZER = "src/initializers/mailbox.cr"
    ROUTES      = "src/mailboxes/routes.cr"
    # The variable with the request, and the one naming the file the script writes its answer to.
    REQUEST = "AZU_MAILBOX_REQUEST"
    OUTPUT  = "AZU_MAILBOX_OUTPUT"

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    # Whether the installed azu has it.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # Whether it can say which mails there are.
    def self.reports?(dir : String = ".") : Bool
      path = File.join(dir, REPORTS)
      available?(dir) && File.exists?(path) && File.read(path).includes?("inbound_mail_kept")
    end

    # Whether the app loads it.
    def self.installed?(dir : String = ".") : Bool
      Dir.glob(File.join(dir, "src", "**", "*.cr")).any? { |file| File.read(file).matches?(/^\s*require "azu\/mailbox\/(?:cql|ingress)"/m) }
    end

    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/mailbox/cql"

        def __azu_mailbox_routes
          setup = Azu::Instrumentation.inbound_mail_setup.not_nil!.call(Azu::CONFIG)
          {ok: true, routes: setup.routes.map { |route| {takes: route.takes, mailbox: route.mailbox} }, queued: setup.queued}
        end

        def __azu_mailbox_list
          read = Azu::Instrumentation.inbound_mail_kept || raise "no schema has its tables: Azu::Mailbox.bind is missing"
          kept = read.call
          recent = kept.recent.map do |row|
            {id: row.id, at: row.created_at.to_utc.to_rfc3339, provider: row.provider, status: row.status, mailbox: row.mailbox, bytes: row.byte_size}
          end
          {ok: true, mails: {counts: kept.counts, late: kept.late, recent: recent}}
        end

        # Why a person should agree before a mailbox runs, which can answer a mail.
        def __azu_mailbox_doubt : String?
          return "this is \#{Azu::CONFIG.env.to_s.downcase}" if Azu.strict_environment?
          transport = Azu::CONFIG.mail.transport
          "the app really sends mail (\#{transport.name})" if transport.real?
        end

        # Keeps the mail without its routes in sight: then it is not queued, and no worker takes it before `route` does.
        def __azu_mailbox_receive(path : String, to : String?) : Azu::Mailbox::InboundEmail
          routes = Azu::CONFIG.mailbox.router.routes
          kept = routes.dup
          routes.clear
          Azu::Mailbox::InboundEmail.receive!(File.open(path, &.getb_to_end), provider: "file", recipient: to)
        ensure
          routes.try { |list| kept.try { |all| list.concat(all) } }
        end

        def __azu_mailbox_deliver(request : JSON::Any)
          doubt = __azu_mailbox_doubt unless request["yes"].as_bool
          return {ok: true, confirm: doubt} if doubt
          email = __azu_mailbox_receive(request["path"].as_s, request["to"].as_s?)
          error = nil
          processed = begin
            email.route
          rescue ex
            error = "\#{ex.class}: \#{ex.message}"
            true
          end
          {ok: true, mail: {id: email.id, status: email.status.to_s.downcase, mailbox: email.mailbox, processed: processed, duplicate: email.duplicate?, error: error}}
        end

        def __azu_mailbox_incinerate(request : JSON::Any)
          age = request["older_than_days"].as_i?.try(&.days) || Azu::CONFIG.mailbox.keep_for
          return {ok: true, mails: Azu::Mailbox::InboundEmail.incinerate(age)} unless request["dry_run"].as_bool
          before = Azu::Clock.now - age
          finished = [Azu::Mailbox::Status::Delivered, Azu::Mailbox::Status::Bounced, Azu::Mailbox::Status::Failed]
          {ok: true, mails: Azu::Mailbox::InboundEmail.where { status.in(finished) & (created_at < before) }.count}
        end

        def __azu_mailbox_answer(request : JSON::Any) : String
          case request["action"].as_s
          when "routes"  then __azu_mailbox_routes.to_json
          when "list"    then __azu_mailbox_list.to_json
          when "deliver" then __azu_mailbox_deliver(request).to_json
          else                __azu_mailbox_incinerate(request).to_json
          end
        rescue ex
          {ok: false, error: "\#{ex.class}: \#{ex.message}"}.to_json
        end

        File.write(ENV["#{OUTPUT}"], __azu_mailbox_answer(JSON.parse(ENV["#{REQUEST}"])))
        CRYSTAL
    end

    # Runs the script from the project directory with *request* and gives its answer.
    def self.call(app_file : String, request, runner : Runner, dir : String = Dir.current) : JSON::Any
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      ScratchFile.with("tmp_mailbox_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {REQUEST => request.to_json, OUTPUT => report} of String => String?)
          unless code.zero? && File.exists?(report)
            raise Error.new("the application could not be loaded to ask its mailbox:\n#{output.lines.last(20).join('\n')}")
          end
          answer(File.read(report))
        ensure
          File.delete?(report)
        end
      end
    end

    def self.answer(content : String) : JSON::Any
      document = JSON.parse(content)
      return document if document["ok"]?.try(&.as_bool?)
      message = document["error"]?.try(&.as_s?) || "the mailbox did not answer"
      message += ". Are its tables there? Run azu db:migrate" if message.includes?("azu_inbound_")
      raise Error.new(message)
    rescue ex : JSON::ParseException
      raise Error.new("the application's answer is not valid JSON: #{ex.message}")
    end

    # What `mailbox:list` prints.
    def self.lines(mails : JSON::Any) : Array(String)
      counts = mails["counts"].as_h.compact_map { |status, count| "#{count} #{status}" unless count.as_i64.zero? }
      return ["No mail came yet"] if counts.empty?
      lines = [counts.join(", ")]
      late = mails["late"].as_i64
      lines << "#{late} wait#{"s" if late == 1} for more than 5 minutes: is azu jobs:worker running?" unless late.zero?
      lines + mails["recent"].as_a.map { |mail| line(mail) }
    end

    private def self.line(mail : JSON::Any) : String
      at = mail["at"].as_s.sub('T', ' ').rchop('Z')
      "#{mail["id"]}  #{at}  #{mail["provider"].as_s.ljust(8)}  #{mail["status"].as_s.ljust(10)} #{mail["bytes"].as_i64.humanize_bytes.ljust(8)}  #{mail["mailbox"].as_s? || "-"}"
    end

    def self.count(mails : Int64) : String
      "#{mails} mail#{"s" unless mails == 1}"
    end
  end
end
