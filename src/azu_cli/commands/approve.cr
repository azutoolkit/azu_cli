require "./base"
require "./dashboard_person"
require "./change_text"

module AzuCLI::Commands
  # Signs what `azu connect` asks for. A person reads it and decides: there is no --yes, and it needs a terminal.
  class Approve < Base
    include DashboardPerson
    include ChangeText

    REFUSAL = "approving is a person's decision: run it in a terminal"

    # An app refuses an answer to an older question.
    ASKED_WITHIN = 4.hours

    @file : String? = nil
    @minutes : Int32? = nil
    @revoke = false

    def initialize
      super("approve", "Approve that somebody looks at a production dashboard, with your SSH key, at a terminal")
    end

    def role : String
      "approver"
    end

    def supports_json? : Bool
      false
    end

    protected def usage_arguments : String
      "[--revoke [APP]] [options]"
    end

    protected def options(parser : OptionParser) : Nil
      parser.on("--minutes N", "Approve a shorter time than was asked for") { |value| @minutes = whole(value, "--minutes") }
      person_options(parser)
      parser.on("--request FILE", "Read the request (with --revoke: the approval) from a file instead of asking for it") { |value| @file = value }
      parser.on("--revoke", "Take an approval back, on the instance that APP, --ssh or --url reaches") { @revoke = true }
      parser.on("--ssh TARGET", "With --revoke: the SSH host of the app") { |value| @ssh = value }
      parser.on("--url URL", "With --revoke, in place of --ssh: the listener behind a VPN or a port-forward") { |value| @url = value }
      parser.on("--remote-port PORT", "With --revoke: the port of the listener on the host (default: 7070)") { |value| @port = whole(value, "--remote-port") }
    end

    def execute : Result
      return usage_error("azu approve takes no arguments: copy the request and run it, or paste it when it asks") unless positional.size <= (@revoke ? 1 : 0)
      return usage_error(REFUSAL) unless terminal.call
      return set_up if @setup
      @revoke ? take_back : approve
    rescue ex : ArgumentError | URI::Error
      usage_error(ex.message || "Invalid options")
    rescue ex : Remote::SSHSigner::Failed | Remote::Deployment::Refused | IO::Error | OpenSSL::Error
      error(ex.message || "Could not approve")
    end

    private def approve : Result
      own = own_key || return error("Not approved: there is no key to sign with. Then: azu approve --setup")
      request = requested
      return sign(own, *request) if request.is_a?(Tuple)
      show(request)
      return error("You cannot approve your own request") if request.key == own.fingerprint
      asked = Time.utc - Time.unix(request.asked_at)
      return error("This was asked #{asked.total_hours.to_i} hours ago; ask for a new request") if asked > ASKED_WITHIN
      minutes = @minutes || request.minutes
      return usage_error("--minutes can only shorten the #{request.minutes} that were asked for") if minutes > request.minutes
      name = person
      minutes = decided("Let #{request.person} #{request.edit? ? "ask for changes of" : "look at"} #{request.url} for #{minutes} minutes, as #{name}?", minutes) || return error("Not approved")

      document = Remote::Documents::Approval.new(request, name, minutes).to_json
      signed = Remote::Documents::Signed.new(document, own.sign(document, Remote::Documents::Approval::NAMESPACE))
      memory.give(signed)
      hand_over(signed.to_message, "Approved until #{signed.ends_at.to_local.to_s("%H:%M")}. Send this back; without their SSH key it is worth nothing.")
      success
    end

    # One change of somebody in edit mode: it is made with this signature, and only it.
    private def sign(own : Remote::SSHSigner, change : Remote::Documents::Change, document : String) : Result
      stdout.puts
      {"Who" => change.person, "Their key" => change.key}.each { |label, value| stdout.puts "  #{label.ljust(9)} #{value}" }
      stdout.puts
      show(change)
      stdout.puts "  In their words:"
      {"reason" => change.reason, "ticket" => change.ticket || "-"}.each { |label, value| quote("#{label}: #{value}") }
      stdout.puts "\n  Check with them that they sent it, over a way you trust.\n\n"
      return error("You cannot approve your own change") if change.key == own.fingerprint
      left = change.left.total_minutes.ceil.to_i
      return error("The time for this change is over; they have to ask for it again") if left <= 0
      return usage_error("--minutes is for a visit, and this is a change") if @minutes
      return error("Not signed") unless yes?("#{change.title} on #{change.url}: sign this? It is made as soon as they have your answer; there are #{left} minutes left")
      answer = Remote::Documents::ChangeSignature.new(change.id, signed(document, own))
      hand_over(answer.to_message(change, person), "Signed. Send this back.")
      success
    end

    private def read(text : String) : Remote::Documents::Request | {Remote::Documents::Change, String}
      change = text.rindex(Remote::Documents::Change::PREFIX)
      request = text.rindex(Remote::Documents::Request::PREFIX)
      change && (request.nil? || request < change) ? Remote::Documents::Change.read(text) : Remote::Documents::Request.read(text)
    end

    # From the file, from the clipboard when a request is on it, or pasted.
    private def requested : Remote::Documents::Request | {Remote::Documents::Change, String}
      if file = @file
        return read(File.read(file))
      end
      copied = desktop.paste
      if copied && {Remote::Documents::Request::PREFIX, Remote::Documents::Change::PREFIX}.any? { |prefix| copied.includes?(prefix) }
        begin
          return read(copied).tap { STDERR.puts "This request is on your clipboard:" }
        rescue ex : Remote::Documents::Malformed
          STDERR.puts "The request on your clipboard cannot be used. #{ex.message}."
        end
      end
      take("the request") { |text| read(text) }
    end

    # The minutes a person says yes to.
    private def decided(question : String, minutes : Int32) : Int32?
      answer = Remote::Paste.answer(input, "#{question} [y/N, or fewer minutes]: ").try(&.strip.downcase)
      return minutes if answer.in?("y", "yes")
      answer.try(&.to_i?).try { |fewer| fewer if 0 < fewer <= minutes }
    end

    private def show(request : Remote::Documents::Request) : Nil
      stdout.puts
      {"Deployment" => request.url, "Who" => request.person, "Their key" => request.key, "May" => request.edit? ? "see the dashboard and ask for changes: you or another approver signs each one" : "see the dashboard; change nothing",
       "Minutes" => request.minutes.to_s, "Asked at" => Time.unix(request.asked_at).to_local.to_s("%F %H:%M")}.each { |label, value| stdout.puts "  #{label.ljust(11)} #{value}" }
      stdout.puts "\n  In their words:"
      {"app" => request.app, "reason" => request.reason, "ticket" => request.ticket || "-"}.each { |label, value| quote("#{label}: #{value}") }
      stdout.puts "\n  Anybody can write a request. Check with them that they sent it, over a way you trust.\n\n"
    end

    # Short lines, each marked as the asker's: a long text must not go on in a line that looks like one of azu's.
    private def quote(text : String) : Nil
      Remote::Documents.rows(text, {columns - 5, 60}.min).each { |row| stdout.puts "  > #{row}" }
    end

    private def take_back : Result
      own = signer
      signed = given
      approval = signed.approval
      return error("Not taken back") unless yes?("Take back what #{approval.approver} approved for #{approval.person} on #{approval.url}?")
      choose_app(positional.first?)
      document = Remote::Documents.revocation(signed)
      text = Remote::Documents.join(document, own.sign(document, Remote::Documents::REVOCATION))
      reach do |deployment|
        found = deployment.introduction
        next usage_error("That approval is for #{approval.url}, and this is #{found.url}") unless found.url == approval.url
        deployment.take_back(text)
        memory.forget(signed)
        stdout.puts "Taken back on #{found.instance}. An app that keeps nothing about it needs this for each instance."
        success
      end
    end

    # The approval to take back: from the file, one of those given on this machine, or pasted.
    private def given : Remote::Documents::Signed
      if file = @file
        return Remote::Documents::Signed.read(File.read(file))
      end
      own = memory.given
      return take("the approval to take back") { |text| Remote::Documents::Signed.read(text) } if own.empty?
      own.each_with_index(1) { |signed, number| STDERR.puts "  #{number}  #{signed.approval.person} on #{signed.approval.url} until #{signed.ends_at.to_local.to_s("%H:%M")}: #{signed.approval.reason}" }
      answer = ask("Which one? A number, or p to paste another", "1")
      return take("the approval to take back") { |text| Remote::Documents::Signed.read(text) } if answer == "p"
      answer.to_i?.try { |number| own[number - 1]? if number > 0 } || raise ArgumentError.new("There is no approval #{answer}")
    end

    protected def help_notes : String
      <<-HELP
        Copy the message somebody sent you and run this. It shows who wants to look at what, and why; answer y, or a
        smaller number of minutes. Your SSH key signs (ssh-keygen asks for the passphrase, or the touch of a hardware
        key), and the answer is on your clipboard to send back. The app checks the signature against its own list of
        approvers. It needs a terminal and has no --yes: a script or an agent cannot approve for you.

        Exit codes: 0 signed or taken back, 1 not approved or refused, 2 invalid usage or no terminal.
        HELP
    end

    def examples : Array(String)
      ["azu approve --setup", "azu approve", "azu approve --minutes 30", "azu approve --revoke azu-production"]
    end
  end
end
