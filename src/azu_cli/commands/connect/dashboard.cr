require "../../remote/relay"
require "../dashboard_person"

module AzuCLI::Commands
  # The dev dashboard of `azu connect`. Nothing of the project is loaded, and no key is written to a file.
  class Connect
    # The app's setting with the people who may look.
    PEOPLE = "REMOTE_DASHBOARD_PEOPLE"

    private def dashboard : Result
      check_target
      return error("azu connect needs an interactive terminal") unless terminal.call
      return set_up if @setup
      own = own_key || return error("Not connected: there is no key to sign with")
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
      check_edit(app)
      return relay(deployment, signer, enter(deployment, signer)) if app.approval == "none"
      return error("#{app.app} asks an OAuth server (#{app.hints["issuer"]?}) who may look; this version of azu cannot sign in there") unless app.approval == "signed"
      relay(deployment, signer, again(deployment, signer) || start(deployment, signer, approval(deployment, signer)))
    ensure
      deployment.finish rescue nil # it ends by itself when nobody looks
    end

    # On the person's own word: they are on the app's list, which has nobody who approves.
    private def enter(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Deployment::Started
      app = deployment.introduction
      raise ArgumentError.new("#{app.app} wants no approval: leave --approval out") if @approval
      stdout.puts "#{app.app}, #{app.url}"
      @reason = ask("#{question} The app writes it down") if @reason.blank?
      key = Remote::SessionKey.new
      document = Remote::Documents.entry(app.url, @reason, @ticket, minutes(app), key.thumbprint, deployment.now, @edit)
      announce(signer)
      deployment.start(Remote::Documents.join(document, signer.sign(document, Remote::Documents::ENTRY)), key)
    rescue ex : Remote::Deployment::Refused
      raise ex unless ex.code == "invalid_token" && app && signer
      touch = " It may also want a hardware key (ssh-keygen -t ed25519-sk)." if app.hints["touch"]? == "true"
      hand_over("; #{entry_for(signer)}", "#{app.app} does not know your key.#{touch} Add this to the end of #{PEOPLE} in its environment, and restart it:")
      raise Remote::Deployment::Refused.new("not_listed", "You are not on the list of #{app.app} yet")
    end

    private def entry_for(signer : Remote::SSHSigner) : String
      "#{likely_name} #{signer.public_line}"
    end

    private def announce(signer : Remote::SSHSigner) : Nil
      STDERR.puts "Signing in with #{signer.path}. A hardware key waits for your touch."
    end

    private def question : String
      @edit ? "What do you want to change, and why?" : "Why do you want to look?"
    end

    private def minutes(app : Remote::Deployment::Introduction) : Int32
      longest = longest(app)
      minutes = @minutes || {usual, longest}.min
      raise ArgumentError.new("#{app.app} allows #{longest} minutes at most#{" in edit mode" if @edit}") if minutes > longest
      minutes
    end

    private def usual : Int32
      @edit ? 30 : 60
    end

    private def longest(app : Remote::Deployment::Introduction) : Int32
      app.hints[@edit ? "edit_minutes" : "max_minutes"]?.try(&.to_i?) || Int32::MAX
    end

    # The session that an approval of before still allows. One that was given for something else is not used for this.
    private def again(deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Deployment::Started?
      return if @approval
      signed = memory.received(deployment.introduction.url, signer.fingerprint, deployment.now) || return
      return unless signed.approval.scope == edit_scope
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
      announce(signer)
      token = "#{signed.to_token}.#{Remote::Documents.join(document, signer.sign(document, Remote::Documents::SESSION))}"
      deployment.start(token, key).tap { memory.receive(signed) }
    end

    private def relay(deployment : Remote::Deployment, signer : Remote::SSHSigner, session : Remote::Deployment::Started) : Result
      questions = Remote::Questions.new(deployment, session.person, signer.fingerprint) if @edit
      relay = Remote::Relay.new(deployment, questions)
      relay.start
      stdout.puts "\n#{deployment.introduction.app} (#{session.environment}, #{deployment.introduction.instance}), #{@edit ? "EDIT MODE" : "read-only"} for #{session.person} until #{clock(session.ends_at)}"
      stdout.puts "Each change you ask for in the browser waits here for your answer." if @edit
      stdout.puts "Opening your browser. If nothing happens:" if @open && desktop.open(relay.link)
      stdout.puts "Open #{relay.link}\nThe link works once. Ctrl-C ends the session."
      left = session.ends_at - deployment.now
      questions ? answer(questions, deployment, signer, left) : (sleep left if left.positive?)
      stdout.puts "The time is over."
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
      if @reason.blank?
        @reason = ask("#{question} The approver reads it, and the app keeps it")
        raise ArgumentError.new("Say why (--reason)") if @reason.blank?
        @minutes ||= whole(ask("For how many minutes?", {usual, longest(app)}.min.to_s), "The time")
      end
      Remote::Documents::Request.new(app.url, app.app, name, signer.fingerprint, @reason, @ticket, minutes(app), deployment.now.to_unix, edit_scope)
    end

    # Says here what the app would only refuse.
    private def usable(signed : Remote::Documents::Signed, deployment : Remote::Deployment, signer : Remote::SSHSigner) : Remote::Documents::Signed
      approval = signed.approval
      raise Remote::Documents::Malformed.new("This approval is for #{approval.url}, and this is #{deployment.introduction.url}") unless approval.url == deployment.introduction.url
      raise Remote::Documents::Malformed.new("This approval is for the key #{approval.key}, and yours is #{signer.fingerprint}") unless approval.key == signer.fingerprint
      raise Remote::Documents::Malformed.new("This approval is #{@edit ? "only for looking" : "for edit mode: run azu connect --edit"}") unless approval.scope == edit_scope
      raise Remote::Documents::Malformed.new("This approval ended at #{signed.ends_at.to_local}") if signed.ends_at <= deployment.now
      signed
    end

    private def refusal(ex : Remote::Deployment::Refused) : String
      return nothing_there if ex.code == "nothing"
      return ex.message.to_s unless ex.code == "invalid_token"
      "The app does not accept this approval. Its list must have you (#{person}, with this key) under asker and the person who signed under approver, " \
      "the approval must not be longer than it allows or taken back, and it may ask for a hardware key. azu connect --setup prints your line for the list"
    end

    # It was never turned on, as far as one can tell from here.
    private def nothing_there : String
      hand_over(%(#{PEOPLE}="#{entry_for(signer)}"), "No dashboard answers on port #{port} of #{@url || @ssh}. To turn it on, set this in the environment of the app and restart it:")
      "No dashboard to connect to. The app needs azu/dev/remote too: https://azutoolkit.org/docs/azu/how-to/deployment/inspect-production"
    end

    private def clock(time : Time) : String
      time.to_local.to_s("%H:%M")
    end
  end
end
