require "./base"
require "../remote/paste"
require "../remote/reach"
require "../remote/ssh_signer"

module AzuCLI::Commands
  # Signs what `azu connect --dashboard` asks for. A person reads it and decides: there is no --yes, and it needs a terminal.
  class Approve < Base
    REFUSAL = "approving is a person's decision: run it in a terminal"

    # An app refuses an answer to an older question.
    ASKED_WITHIN = 4.hours

    @person : String? = nil
    @key : String? = nil
    @file : String? = nil
    @minutes : Int32? = nil
    @revoke = false
    @ssh = ""
    @url : String? = nil
    @port = 7070

    # Whether a person is at the keyboard, and what they type; replaced in specs.
    property terminal : Proc(Bool) = -> { STDIN.tty? }
    property input : IO = STDIN

    def initialize
      super("approve", "Approve that somebody looks at a production dashboard, with your SSH key, at a terminal")
    end

    def supports_json? : Bool
      false
    end

    protected def options(parser : OptionParser) : Nil
      parser.on("--as NAME", "Your name in the app's list of approvers (default: your user name)") { |value| @person = value }
      parser.on("--key PATH", "Your Ed25519 SSH key (default: ~/.ssh/id_ed25519_sk or id_ed25519)") { |value| @key = value }
      parser.on("--request FILE", "Read the request (with --revoke: the approval) from a file instead of asking for it") { |value| @file = value }
      parser.on("--minutes N", "Approve a shorter time than was asked for") { |value| @minutes = whole(value, "--minutes") }
      parser.on("--revoke", "Take an approval back, on the instance that --ssh or --url reaches") { @revoke = true }
      parser.on("--ssh TARGET", "With --revoke: the SSH host of the app") { |value| @ssh = value }
      parser.on("--url URL", "With --revoke, in place of --ssh: the listener behind a VPN or a port-forward") { |value| @url = value }
      parser.on("--remote-port PORT", "With --revoke: the port of the listener on the host (default: 7070)") { |value| @port = whole(value, "--remote-port") }
    end

    def execute : Result
      return usage_error("azu approve takes no arguments: paste the request when it asks") unless positional.empty?
      return usage_error(REFUSAL) unless terminal.call
      @revoke ? take_back : approve
    rescue ex : ArgumentError | URI::Error
      usage_error(ex.message || "Invalid options")
    rescue ex : Remote::SSHSigner::Failed | Remote::Deployment::Refused | IO::Error | OpenSSL::Error
      error(ex.message || "Could not approve")
    end

    private def approve : Result
      signer = Remote::SSHSigner.find(@key)
      request = given("Paste the request:") { |text| Remote::Documents::Request.read(text) }
      show(request)
      return error("You cannot approve your own request") if request.key == signer.fingerprint
      asked = Time.utc - Time.unix(request.asked_at)
      return error("This was asked #{asked.total_hours.to_i} hours ago; ask for a new request") if asked > ASKED_WITHIN
      minutes = @minutes || request.minutes
      return usage_error("--minutes can only shorten the #{request.minutes} that were asked for") if minutes > request.minutes
      return error("Not approved") unless agreed?("Let #{request.person} look at #{request.url} for #{minutes} minutes, as #{person}?")

      document = Remote::Documents::Approval.new(request, person, minutes).to_json
      signed = Remote::Documents::Signed.new(document, signer.sign(document, Remote::Documents::Approval::NAMESPACE))
      stdout.puts "\nSend this back. Without their SSH key it is worth nothing. The time runs until #{signed.ends_at.to_local.to_s("%H:%M")}.\n\n#{signed.to_text}"
      success
    end

    private def show(request : Remote::Documents::Request) : Nil
      stdout.puts
      {"Deployment" => request.url, "Who" => request.person, "Their key" => request.key, "May" => "see the dashboard; change nothing",
       "Minutes" => request.minutes.to_s, "Asked at" => Time.unix(request.asked_at).to_local.to_s("%F %H:%M")}.each { |label, value| stdout.puts "  #{label.ljust(11)} #{value}" }
      stdout.puts "\n  In their words:"
      {"app" => request.app, "reason" => request.reason, "ticket" => request.ticket || "-"}.each { |label, value| quote("#{label}: #{value}") }
      stdout.puts "\n  Anybody can write a request. Check with them that they sent it, over a way you trust.\n\n"
    end

    # Short lines, each marked as the asker's: a long text must not go on in a line that looks like one of azu's.
    private def quote(text : String) : Nil
      text.each_char.each_slice(60) { |line| stdout.puts "  > #{line.join}" }
    end

    private def take_back : Result
      signer = Remote::SSHSigner.find(@key)
      signed = given("Paste the approval to take back:") { |text| Remote::Documents::Signed.read(text) }
      approval = signed.approval
      return error("Not taken back") unless agreed?("Take back what #{approval.approver} approved for #{approval.person} on #{approval.url}?")
      document = Remote::Documents.revocation(signed)
      text = Remote::Documents.join(document, signer.sign(document, Remote::Documents::REVOCATION))
      Remote.reach(@ssh, @url, @port) do |deployment|
        deployment.take_back(text)
        stdout.puts "Taken back on #{deployment.introduction.instance}. An app that keeps nothing about it needs this for each instance."
      end
      success
    end

    private def given(question : String, & : String -> T) : T forall T
      if file = @file
        return yield File.read(file)
      end
      STDERR.puts question
      Remote::Paste.read(input) { |text| yield text }
    end

    private def agreed?(question : String) : Bool
      STDERR.print "#{question} [y/N]: "
      input.gets.try(&.strip.downcase).in?("y", "yes")
    end

    private def person : String
      @person.presence || ENV["USER"]?.presence || ENV["LOGNAME"]?.presence || raise ArgumentError.new("Say who you are with --as")
    end

    private def whole(value : String, name : String) : Int32
      number = value.to_i?
      raise ArgumentError.new("#{name} must be a whole number above 0") unless number && number > 0
      number
    end

    protected def help_notes : String
      <<-HELP
        Reads a request of azu connect --dashboard, shows what is asked, and signs it with your SSH key (ssh-keygen asks
        for the passphrase, or the touch of a hardware key). The app checks the signature against its own list of
        approvers. It needs a terminal and has no --yes: a script or an agent cannot approve for you.

        Exit codes: 0 signed or taken back, 1 not approved or refused, 2 invalid usage or no terminal.
        HELP
    end

    def examples : Array(String)
      ["azu approve", "azu approve --as sam --minutes 30", "azu approve --revoke --ssh azu-production"]
    end
  end
end
