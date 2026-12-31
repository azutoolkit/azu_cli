require "../../remote/relay"
require "../dashboard_person"

module AzuCLI::Commands
  # The dev dashboard of `azu connect`. Nothing of the project is loaded, and no key is written to a file.
  class Connect
    private def dashboard : Result
      check_target
      return error("azu connect needs an interactive terminal") unless terminal.call
      return set_up if @setup
      own = own_key || return error("Without a key nobody can approve you. Then: azu connect --setup")
      choose_app(positional.first?)
      deployment : Remote::Deployment? = nil
      reach(-> { deployment.try(&.finish); desktop.close }) do |reached|
        deployment = reached
        look(reached, own)
      end
    rescue ex : ArgumentError | URI::Error
      usage_error(ex.message || "Invalid options")
    rescue ex : Remote::SSHSigner::Failed | IO::Error | OpenSSL::Error
      error(ex.message || "Could not connect")
    rescue ex : Remote::Deployment::Refused
      error(refusal(ex))
    end

    private def check_target : Nil
      raise ArgumentError.new("--snapshot and --dashboard are two ways to look: give one") unless @snapshot.empty?
      raise ArgumentError.new("azu connect goes to one app (got #{positional.join(" ")})") if positional.size > 1
      raise ArgumentError.new("Give #{positional.first} or --ssh/--url, and not both") if positional.first? && (@ssh.presence || @url.presence)
    end

    private def look(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Result
      app = deployment.introduction
      return error("#{app.app} asks an OAuth server (#{app.hints["issuer"]?}) who may look; this version of azu cannot sign in there") unless app.approval == "signed"
      relay(deployment, again(deployment, signer) || start(deployment, signer, approval(deployment, signer)))
    ensure
      deployment.finish rescue nil # it ends by itself when nobody looks
    end

    # The session that an approval of before still allows. One that was given for something else is not used for this.
    private def again(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Deployment::Started?
      return if @approval
      signed = memory.received(deployment.introduction.url, signer.fingerprint, deployment.now) || return
      return unless {"", signed.approval.reason}.includes?(@reason) && {nil, signed.approval.ticket}.includes?(@ticket) && @minutes.nil?
      stdout.puts "#{signed.approval.approver} approved this until #{clock(signed.ends_at)}: #{signed.approval.reason}"
      start(deployment, signer, signed)
    rescue ex : Remote::Deployment::Refused
      raise ex unless ex.code == "invalid_token" && signed
      memory.forget(signed)
      stdout.puts "The app does not take that approval any more. Ask again."
    end

    private def start(deployment : Remote::Deployment, signer : Remote::SSHSigner, signed : Remote::Documents::Signed) : Remote::Deployment::Started
      key = Remote::SessionKey.new
      document = Remote::Documents.session(signed, key.thumbprint)
      STDERR.puts "Signing in with #{signer.path}. A hardware key waits for your touch."
      token = "#{signed.to_token}.#{Remote::Documents.join(document, signer.sign(document, Remote::Documents::SESSION))}"
      deployment.start(token, key).tap { memory.receive(signed) }
    end

    private def relay(deployment : Remote::Deployment, session : Remote::Deployment::Started) : Result
      relay = Remote::Relay.new(deployment)
      relay.start
      stdout.puts "\n#{deployment.introduction.app} (#{session.environment}, #{deployment.introduction.instance}), read-only for #{session.person} until #{clock(session.ends_at)}"
      stdout.puts "Opening your browser. If nothing happens:" if @open && desktop.open(relay.link)
      stdout.puts "Open #{relay.link}\nThe link works once. Ctrl-C ends the session."
      left = session.ends_at - deployment.now
      sleep left if left.positive?
      stdout.puts "The time that was approved is over."
      success
    ensure
      relay.try(&.stop)
      desktop.close
    end

    # The approval from the file, or the one that comes back for a request printed here.
    private def approval(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Documents::Signed
      if file = @approval
        return usable(Remote::Documents::Signed.read(File.read(file)), deployment, signer)
      end
      hand_over(request(deployment, signer).to_message, "Send this to somebody who may approve, for example in chat.")
      take("the answer") { |text| usable(Remote::Documents::Signed.read(text), deployment, signer) }
    end

    private def request(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Documents::Request
      app = deployment.introduction
      stdout.puts "#{app.app}, #{app.url}"
      name = person
      longest = app.hints["max_minutes"]?.try(&.to_i?)
      if @reason.blank?
        @reason = ask("Why do you want to look? The approver reads it, and the app keeps it")
        raise ArgumentError.new("Say why you want to look (--reason)") if @reason.blank?
        @minutes ||= whole(ask("For how many minutes?", {60, longest || 60}.min.to_s), "The time")
      end
      minutes = @minutes || {60, longest || 60}.min
      raise ArgumentError.new("#{app.app} allows #{longest} minutes at most") if longest && minutes > longest
      Remote::Documents::Request.new(app.url, app.app, name, signer.fingerprint, @reason, @ticket, minutes, deployment.now.to_unix)
    end

    # Says here what the app would only refuse.
    private def usable(signed : Remote::Documents::Signed, deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Documents::Signed
      approval = signed.approval
      raise Remote::Documents::Malformed.new("This approval is for #{approval.url}, and this is #{deployment.introduction.url}") unless approval.url == deployment.introduction.url
      raise Remote::Documents::Malformed.new("This approval is for the key #{approval.key}, and yours is #{signer.fingerprint}") unless approval.key == signer.fingerprint
      raise Remote::Documents::Malformed.new("This approval ended at #{signed.ends_at.to_local}") if signed.ends_at <= deployment.now
      signed
    end

    private def refusal(ex : Remote::Deployment::Refused) : String
      return ex.message.to_s unless ex.code == "invalid_token"
      "The app does not accept this approval. Its list must have you (#{person}, with this key) under asker and the person who signed under approver, " \
      "the approval must not be longer than it allows or taken back, and it may ask for a hardware key. azu connect --setup prints your line for the list"
    end

    private def clock(time : Time) : String
      time.to_local.to_s("%H:%M")
    end
  end
end
