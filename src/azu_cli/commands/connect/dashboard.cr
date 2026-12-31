require "../../remote/paste"
require "../../remote/reach"
require "../../remote/relay"
require "../../remote/ssh_signer"

module AzuCLI::Commands
  # `azu connect --dashboard`. Nothing of the project is loaded, and no key or approval is written to a file.
  class Connect
    private def dashboard : Result
      return usage_error("--snapshot and --dashboard are two ways to look: give one") unless @snapshot.empty?
      return usage_error("Say why with --reason: the approver reads it, and it is kept with the session") if @reason.blank?
      return error("azu connect needs an interactive terminal") unless terminal.call
      signer = Remote::SSHSigner.find(@key)
      deployment : Remote::Deployment? = nil
      Remote.reach(@ssh, @url, @port, -> { deployment.try(&.finish) }) do |reached|
        deployment = reached
        look(reached, signer)
      end
    rescue ex : ArgumentError | URI::Error
      usage_error(ex.message || "Invalid options")
    rescue ex : Remote::SSHSigner::Failed | IO::Error | OpenSSL::Error
      error(ex.message || "Could not connect")
    rescue ex : Remote::Deployment::Refused
      error(refusal(ex))
    end

    private def look(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Result
      app = deployment.introduction
      return error("#{app.app} asks an OAuth server (#{app.hints["issuer"]?}) who may look; this version of azu cannot sign in there") unless app.approval == "signed"
      signed = approval(deployment, signer)
      key = Remote::SessionKey.new
      document = Remote::Documents.session(signed, key.thumbprint)
      STDERR.puts "Signing in with #{signer.path}. A hardware key waits for your touch."
      token = "#{signed.to_token}.#{Remote::Documents.join(document, signer.sign(document, Remote::Documents::SESSION))}"
      session = deployment.start(token, key)
      relay(deployment, session)
    ensure
      deployment.finish rescue nil # it ends by itself when nobody looks
    end

    private def relay(deployment : Remote::Deployment, session : Remote::Deployment::Started) : Result
      relay = Remote::Relay.new(deployment)
      relay.start
      stdout.puts "\n#{deployment.introduction.app} (#{session.environment}, #{deployment.introduction.instance}), read-only for #{session.person} until #{session.ends_at.to_local.to_s("%H:%M")}"
      stdout.puts "Open #{relay.link}\nThe link works once. Ctrl-C ends the session."
      left = session.ends_at - deployment.now
      sleep left if left.positive?
      stdout.puts "The time that was approved is over."
      success
    ensure
      relay.try(&.stop)
    end

    # The approval from the file, or the one that comes back for a request printed here.
    private def approval(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Documents::Signed
      if file = @approval
        return usable(Remote::Documents::Signed.read(File.read(file)), deployment, signer)
      end
      request = Remote::Documents::Request.new(deployment.introduction.url, deployment.introduction.app, person, signer.fingerprint, @reason, @ticket, @minutes, deployment.now.to_unix)
      stdout.puts "This is #{request.url}. Send this to somebody who may approve. They run: azu approve\n\n#{request.to_text}\n"
      stdout.puts "Paste the answer (an approval you were given before works too, until its time is over):"
      Remote::Paste.read(input) { |text| usable(Remote::Documents::Signed.read(text), deployment, signer) }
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
      "the approval must not be longer than it allows or taken back, and it may ask for a hardware key"
    end

    private def person : String
      @person.presence || ENV["USER"]?.presence || ENV["LOGNAME"]?.presence || ""
    end

    private def whole(value : String, name : String) : Int32
      number = value.to_i?
      raise ArgumentError.new("#{name} must be a whole number above 0") unless number && number > 0
      number
    end
  end
end
