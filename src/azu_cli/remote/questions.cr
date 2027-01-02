require "./change"
require "./deployment"

module AzuCLI::Remote
  # What the page asks to change, on its way to the person at the terminal. The page gets to ask, and to see how it went; the
  # answer and the signature are never its.
  class Questions
    MAX_BODY = 64 * 1024
    # A page that asks again and again must leave the person a moment to end it.
    PAUSE = 3.seconds

    record Question, change : Documents::Change, document : String

    getter asked = Channel(Question).new(1)
    @open = false
    @again : Time::Instant?

    def initialize(@deployment : Deployment, @person : String, @key : String)
    end

    # Has the app write the document for what the page wants, and puts it to the person. Raises `Deployment::Refused`, also while
    # they still have another one in front of them.
    def ask(wanted : String) : Question
      raise Deployment::Refused.new("busy", "Answer the question in the terminal first") if @open
      raise Deployment::Refused.new("busy", "You just said no to a change: wait a moment before you ask again") if @again.try { |again| Time.instant < again }
      @open = true
      begin
        document = @deployment.prepare(wanted)
        question = Question.new(mine(Documents::Change.parse(document)), document)
      rescue ex
        @open = false
        raise ex.is_a?(Documents::Malformed) ? Deployment::Refused.new("unreadable", ex.message.to_s) : ex
      end
      @asked.send(question)
      question
    end

    # The person is done with the question.
    def answered(no : Bool = false) : Nil
      @again = no ? Time.instant + PAUSE : nil
      @open = false
    end

    # An app that writes a document for something else gets no signature.
    private def mine(change : Documents::Change) : Documents::Change
      app = @deployment.introduction
      same = {change.url, change.instance, change.person, change.key, change.jkt} == {app.url, app.instance, @person, @key, @deployment.thumbprint}
      raise Documents::Malformed.new("The app wrote a change for another person, session or deployment") unless same
      change
    end
  end
end
