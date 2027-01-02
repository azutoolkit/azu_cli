require "../../remote/answers"
require "../../remote/questions"
require "../change_text"

module AzuCLI::Commands
  # Edit mode: a change that the page asks for is shown here, and made only after the person says yes and their key (or an
  # approver's) signs it.
  class Connect
    include ChangeText

    # How often the app is asked whether there is still time for an approver.
    ASK_AGAIN = 5.seconds
    # How often a change that takes longer is asked about.
    FOLLOW = 1.second
    # The page has all of it.
    MAX_LINES = 200

    private def edit_scope : String
      @edit ? Remote::Documents::EDIT : Remote::Documents::OBSERVE
    end

    private def check_edit(app : Remote::Deployment::Introduction) : Nil
      return if !@edit || app.edit.present?
      raise ArgumentError.new("#{app.app} lets nothing be changed from here. Its environment needs REMOTE_DASHBOARD_EDIT, such as tasks,flags: " \
                              "https://azutoolkit.org/docs/azu/how-to/deployment/change-production")
    end

    # Puts each question to the person until *left* is over.
    private def answer(questions : Remote::Questions, deployment : Remote::Deployment, signer : Remote::SSHSigner, left : Time::Span) : Nil
      answers = Remote::Answers.new(input)
      over = Time.instant + left
      while (rest = over - Time.instant) > Time::Span.zero
        select
        when question = questions.asked.receive
          sent = decide(question, deployment, signer, answers)
          questions.answered(no: !sent)
        when timeout(rest)
        end
      end
    end

    # Whether the change was signed and sent.
    private def decide(question : Remote::Questions::Question, deployment : Remote::Deployment, signer : Remote::SSHSigner, answers : Remote::Answers) : Bool
      stdout.puts "\a"
      signature = signature(question, deployment, signer, answers)
      unless signature
        deployment.withdraw(question.change.id)
        stdout.puts "Nothing was changed."
        return false
      end
      send(question.change, signature, deployment)
      true
    rescue ex : Remote::Deployment::Refused | Remote::SSHSigner::Failed | Remote::Documents::Malformed | IO::Error | OpenSSL::Error
      # nothing was sent: `send` has words of its own
      deployment.withdraw(question.change.id) rescue nil
      stdout.puts "Nothing was changed. #{ex.message}"
      false
    end

    private def signature(question : Remote::Questions::Question, deployment : Remote::Deployment, signer : Remote::SSHSigner, answers : Remote::Answers) : String?
      show(question.change)
      return approvers(question, deployment, answers) unless deployment.introduction.approval == "none"
      answer = answers.next("#{question.change.title}: make this change? [y/N]: ", question.change.left(deployment.now))
      signed(question.document, signer) if answer.try(&.strip.downcase).in?("y", "yes")
    end

    # The signature of somebody who may approve, for a request printed here. While they read it the app is asked whether there is
    # still time, which also keeps the session from ending.
    private def approvers(question : Remote::Questions::Question, deployment : Remote::Deployment, answers : Remote::Answers) : String?
      change = question.change
      hand_over(Remote::Documents::Change.to_message(change, question.document), "Somebody who may approve has to sign this. Send it to them, for example in chat.")
      STDERR.puts "To drop the change, type n and press Enter."
      lines = -> { answers.line(ASK_AGAIN) { deployment.change(change.id).state == "waiting" || raise Remote::Deployment::Refused.new("over", "The time for this change is over") } }
      take("the answer", lines) do |text|
        next if text.strip.downcase.in?("n", "no")
        answer = Remote::Documents::ChangeSignature.read(text)
        raise Remote::Documents::Malformed.new("This is the answer to another change") unless answer.id == change.id
        answer.signature
      end
    end

    # What the app says of a change that it did not make. After any other answer nobody here knows.
    NOT_MADE = %w[not_signed over busy timeout not_possible audit_failed read_only no_session no_change invalid_token]

    private def send(change : Remote::Documents::Change, signature : String, deployment : Remote::Deployment) : Nil
      state = deployment.make(change.id, signature)
      stdout.puts "Signed. It is going on; you can follow it in the browser too." if state.running?
      while state.running?
        sleep FOLLOW
        state = deployment.change(state.id)
      end
      report(state)
    rescue ex : Remote::Deployment::Refused
      stdout.puts state.nil? && ex.code.in?(NOT_MADE) ? "Nothing was changed. #{ex.message}" : unknown(ex)
    rescue ex : IO::Error | OpenSSL::Error
      stdout.puts unknown(ex)
    end

    private def unknown(ex : Exception) : String
      "It was signed, and may have been made: the app does not say how it ended (#{Remote::Documents.plain(ex.message.to_s)}). Look in its audit log before you ask again."
    end

    private def report(state : Remote::Deployment::ChangeState) : Nil
      said = state.state == "done" ? "Done." : "It #{Remote::Documents.plain(state.state)}."
      stdout.puts state.message ? "#{said} #{Remote::Documents.plain(state.message.to_s)}" : said
      return if state.output.empty?
      lines = Remote::Documents.rows(state.output.chomp, {columns - 4, MIN_WIDTH}.max)
      lines.first(MAX_LINES).each { |line| stdout.puts "  | #{line.rchop("\\n")}" }
      stdout.puts "  (the browser shows the rest)" if lines.size > MAX_LINES
    end
  end
end
