require "base64"
require "digest/sha256"
require "json"

module AzuCLI::Remote
  # The texts with which somebody asks to look at a deployment and somebody else lets them. azu reads the same documents
  # (`src/azu/dev/remote/signed_approvals.cr`) and refuses a field it does not know: change both.
  #
  # None of them is a secret. An approval opens nothing without the SSH key it names.
  module Documents
    MAX_REASON = 300
    MAX_NAME   =  60
    ADDRESS    = /\Ahttps?:\/\/[A-Za-z0-9.:\[\]_-]{1,120}\z/
    KEY        = /\ASHA256:[A-Za-z0-9+\/=]{1,64}\z/
    # What shows nothing, or turns the direction of the text, beside control characters and spaces other than the plain one.
    HIDDEN = {'\u{00AD}'..'\u{00AD}', '\u{034F}'..'\u{034F}', '\u{061C}'..'\u{061C}', '\u{115F}'..'\u{1160}', '\u{17B4}'..'\u{17B5}', '\u{180B}'..'\u{180F}',
              '\u{200B}'..'\u{200F}', '\u{202A}'..'\u{202E}', '\u{2060}'..'\u{206F}', '\u{2800}'..'\u{2800}', '\u{3164}'..'\u{3164}', '\u{FE00}'..'\u{FE0F}',
              '\u{FEFF}'..'\u{FEFF}', '\u{FFA0}'..'\u{FFA0}', '\u{FFF0}'..'\u{FFFB}', '\u{E0000}'..'\u{E0FFF}'}
    OBSERVE = "dashboard:observe"
    # To look, and to ask for changes.
    EDIT = "dashboard:observe dashboard:edit"

    class Malformed < ArgumentError
    end

    # What `azu connect --dashboard` prints for an approver.
    struct Request
      include JSON::Serializable
      include JSON::Serializable::Strict

      PREFIX = "azu-request:"

      getter v : Int32
      getter url : String
      getter app : String
      getter person : String
      # The fingerprint of the person's SSH key.
      getter key : String
      getter scope : String
      getter reason : String
      getter ticket : String?
      getter minutes : Int32
      getter asked_at : Int64

      def initialize(@url, @app, @person, @key, reason : String, ticket : String?, @minutes, @asked_at = Time.utc.to_unix, @scope = OBSERVE)
        @v = 1
        @reason = reason.split.join(' ')
        @ticket = ticket.try(&.split.join(' ')).presence
        check!
      end

      # Finds a request in what somebody pasted.
      def self.read(text : String) : Request
        request = from_json(Documents.decode(Documents.after(PREFIX, text, 1)[0]))
        request.check!
        request
      rescue JSON::ParseException
        raise Malformed.new("This is not a request of azu connect --dashboard, or one of a newer version")
      end

      def to_text : String
        "#{PREFIX}#{Documents.encode(to_json)}."
      end

      # For a chat: says what it is to somebody who never saw one.
      def to_message : String
        about = ticket.try { |ticket| " (#{ticket})" }
        "#{person} asks to #{"change things on and " if edit?}look at #{url} for #{minutes} minutes: #{reason}#{about}\nTo decide, copy this message and run: azu approve\n\n#{Documents.lines(to_text)}"
      end

      def edit? : Bool
        scope == EDIT
      end

      protected def check! : Nil
        raise Malformed.new("The request is of version #{v}; update azu") unless v == 1
        raise Malformed.new("The request asks for something else than looking or edit mode: #{scope.inspect}. Update azu") unless scope.in?(OBSERVE, EDIT)
        Documents.check!(url, person, key, reason, ticket)
        raise Malformed.new("The name of the app cannot be shown") unless Documents.shown?(app, MAX_NAME)
        raise Malformed.new("Say who asks and why (--as, --reason)") if person.blank? || reason.blank?
        raise Malformed.new("The time must be 1 minute or more") unless minutes > 0
      end
    end

    # What an approver signs.
    struct Approval
      include JSON::Serializable
      include JSON::Serializable::Strict

      PREFIX    = "azu-approval:"
      NAMESPACE = "azu-dashboard-approval"

      getter v : Int32
      getter url : String
      getter person : String
      getter key : String
      getter scope : String
      getter reason : String
      getter ticket : String?
      getter minutes : Int32
      getter asked_at : Int64
      getter approver : String
      getter approved_at : Int64
      getter ends_at : Int64

      def initialize(request : Request, @approver, @minutes = request.minutes, now : Time = Time.utc)
        @v, @url, @person, @key, @scope = 1, request.url, request.person, request.key, request.scope
        @reason, @ticket, @asked_at = request.reason, request.ticket, request.asked_at
        @approved_at = now.to_unix
        @ends_at = (now + @minutes.minutes).to_unix
        check!
      end

      protected def check! : Nil
        Documents.check!(url, person, key, reason, ticket)
        raise Malformed.new("The approver's name cannot be shown") unless Documents.shown?(approver, MAX_NAME)
        Time.unix(approved_at)
        Time.unix(ends_at)
      rescue ArgumentError | OverflowError
        raise Malformed.new("The approval has something that cannot be shown")
      end
    end

    # An approval as it was sent: the document to the letter, and its signature.
    record Signed, approval : Approval, document : String, signature : Bytes do
      def self.new(document : String, signature : Bytes) : Signed
        new(Approval.from_json(document), document, signature)
      end

      def self.read(text : String) : Signed
        document, signature = Documents.after(Approval::PREFIX, text, 2)
        signed = new(Documents.decode(document), Documents.bytes(signature))
        signed.approval.check!
        signed
      rescue JSON::ParseException
        raise Malformed.new("This is not an approval of azu approve, or one of a newer version")
      end

      def to_text : String
        "#{Approval::PREFIX}#{to_token}."
      end

      # For a chat, as an answer to `Request#to_message`.
      def to_message : String
        "#{approval.approver} lets #{approval.person} look at #{approval.url} for #{approval.minutes} minutes from now.\nCopy this message and press Enter in azu connect.\n\n#{Documents.lines(to_text)}"
      end

      # The first two parts of the token.
      def to_token : String
        Documents.join(document, signature)
      end

      def id : String
        Digest::SHA256.hexdigest(document)
      end

      def ends_at : Time
        Time.unix(approval.ends_at)
      end
    end

    # What a person signs for themselves where nobody has to approve.
    ENTRY      = "azu-dashboard-entry"
    SESSION    = "azu-dashboard-session"
    REVOCATION = "azu-dashboard-revocation"

    # Lets the key *jkt* look at the deployment at *url*, and with *edit* ask for changes too.
    def self.entry(url : String, reason : String, ticket : String?, minutes : Int32, jkt : String, now : Time, edit : Bool = false) : String
      reason, ticket = reason.split.join(' '), ticket.try(&.split.join(' ')).presence
      raise Malformed.new("Say why you want to look (--reason)") if reason.blank?
      raise Malformed.new("The reason or the ticket is too long or has characters that cannot be shown") unless shown?(reason) && shown?(ticket || "")
      entry = {v: 1, url: url, reason: reason, ticket: ticket, minutes: minutes, entered_at: now.to_unix, ends_at: (now + minutes.minutes).to_unix, jkt: jkt}
      edit ? entry.merge({v: 2, scope: EDIT}).to_json : entry.to_json
    end

    # What the person signs to say which key signs the requests of this session.
    def self.session(signed : Signed, jkt : String) : String
      {v: 1, url: signed.approval.url, approval: signed.id, jkt: jkt}.to_json
    end

    # What an approver signs to take an approval back.
    def self.revocation(signed : Signed) : String
      {v: 1, url: signed.approval.url, approval: signed.id}.to_json
    end

    # What people read on a terminal before they decide, so nothing in it may hide, move or imitate what is on the screen.
    def self.check!(url : String, person : String, key : String, reason : String, ticket : String?) : Nil
      raise Malformed.new("#{url.inspect[0, 200]} is no address of a deployment") unless url.matches?(ADDRESS)
      raise Malformed.new("The key is not named by a fingerprint") unless key.matches?(KEY)
      return if shown?(person, MAX_NAME) && shown?(reason) && shown?(ticket || "")
      raise Malformed.new("The name, the reason or the ticket is too long or has characters that cannot be shown")
    end

    # In lines that every terminal takes when they are pasted: macOS cuts one off at 1024 characters.
    def self.lines(text : String) : String
      text.scan(/.{1,76}/).join('\n', &.[0])
    end

    # Whether *text* is shown on a terminal as it is. Several spaces could push the end of a line out of sight.
    def self.shown?(text : String, limit : Int32 = MAX_REASON) : Bool
      text.size <= limit && text.valid_encoding? && !text.includes?("  ") && text.each_char.none? { |char| hidden?(char) }
    end

    # A text of the app for the terminal, without what would not be shown.
    def self.plain(text : String) : String
      text.scrub.gsub { |char| hidden?(char) ? '?' : char }[0, MAX_REASON]
    end

    private def self.hidden?(char : Char) : Bool
      char.control? || char.whitespace? && char != ' ' || HIDDEN.any?(&.includes?(char))
    end

    def self.join(document : String, signature : Bytes) : String
      "#{encode(document)}.#{encode(signature)}"
    end

    def self.encode(value : String | Bytes) : String
      Base64.urlsafe_encode(value, padding: false)
    end

    def self.decode(text : String) : String
      String.new(bytes(text)).tap { |decoded| raise Malformed.new("The text is damaged") unless decoded.valid_encoding? }
    end

    def self.bytes(text : String) : Bytes
      Base64.decode(text)
    rescue Base64::Error
      raise Malformed.new("The text is damaged: copy all of it")
    end

    # The *count* parts after *prefix*, each ended by a dot, wherever they are in *text*: a chat may put quotes around them, or
    # break them into lines. The last dot says that nothing is missing. Of several texts the last one counts.
    def self.after(prefix : String, text : String, count : Int32) : Array(String)
      start = text.rindex(prefix) || raise Malformed.new("Paste the text that starts with #{prefix}")
      parts = text[(start + prefix.size)..].split('.', count + 1)
      raise Malformed.new("The end of the text is missing: copy all of it, with the last dot") if parts.size <= count
      parts.first(count).map(&.gsub(/[\s>]+/, ""))
    end
  end
end
