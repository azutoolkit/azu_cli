require "./documents"

module AzuCLI::Remote
  module Documents
    # What a person in edit mode signs, one for each change. The app writes it, and keeps what it wrote: a signature counts for
    # exactly this text. Everything the change depends on is in `facts`, so a person who read them knows what they sign.
    struct Change
      include JSON::Serializable
      include JSON::Serializable::Strict

      PREFIX    = "azu-change:"
      NAMESPACE = "azu-dashboard-change"
      MAX_LABEL = 60

      getter v : Int32
      getter url : String
      getter app : String
      getter environment : String
      getter instance : String
      getter person : String
      # The fingerprint of the person's SSH key.
      getter key : String
      getter session : String
      # The thumbprint of the session's key.
      getter jkt : String
      getter id : String
      getter kind : String
      getter title : String
      getter facts : Array({String, String})
      getter reason : String
      getter ticket : String?
      getter asked_at : Int64
      getter ends_at : Int64

      # Raises `Malformed` for one that cannot be shown as it is.
      def self.parse(document : String) : Change
        from_json(document).tap(&.check!)
      rescue JSON::ParseException
        raise Malformed.new("This is not a change of azu connect --edit, or one of a newer version")
      end

      # Finds a change in what somebody pasted, and answers the document to the letter too.
      def self.read(text : String) : {Change, String}
        document = Documents.decode(Documents.after(PREFIX, text, 1)[0])
        {parse(document), document}
      end

      # For a chat: says what it is to somebody who never saw one.
      def self.to_message(change : Change, document : String) : String
        "#{change.person} asks to change #{change.url}: #{change.title}\nTo decide, copy this message and run: azu approve\n\n" \
        "#{Documents.lines("#{PREFIX}#{Documents.encode(document)}.")}"
      end

      # How long there is to sign it.
      def left(now : Time = Time.utc) : Time::Span
        Time.unix(ends_at) - now
      end

      protected def check! : Nil
        raise Malformed.new("The change is of version #{v}; update azu") unless v == 1
        Documents.check!(url, person, key, reason, ticket)
        shown = {app, environment, instance, kind}.all? { |text| Documents.shown?(text, MAX_NAME) } && Documents.shown?(title) &&
                facts.all? { |fact| Documents.shown?(fact[0], MAX_LABEL) && fact[1].valid_encoding? }
        raise Malformed.new("The change has something that cannot be shown") unless shown && id.matches?(/\A[0-9a-f]{32}\z/)
        Time.unix(ends_at)
      rescue OverflowError | ArgumentError
        raise Malformed.new("The change has something that cannot be shown")
      end
    end

    # The signature of an approver under a change, on its way back.
    record ChangeSignature, id : String, signature : String do
      PREFIX = "azu-signed:"

      def self.read(text : String) : ChangeSignature
        id, signature = Documents.after(PREFIX, text, 2)
        Documents.bytes(signature)
        new(id, signature)
      end

      def to_message(change : Change, approver : String) : String
        "#{approver} signed this change of #{change.url}: #{change.title}\nCopy this message and press Enter in azu connect.\n\n" \
        "#{Documents.lines("#{PREFIX}#{id}.#{signature}.")}"
      end
    end

    # A text of somebody else for the terminal, in rows that take no more than *width* columns there. What one could not see is written
    # out (`\\n` at the end of a line, `\\u{20}` for a space beside another), so nothing in it hides, moves the cursor or begins a row.
    def self.rows(text : String, width : Int32) : Array(String)
      rows = [""]
      room = width
      written(text.scrub) do |part, ends|
        cells = cells(part)
        rows, room = rows << "", width if cells > room
        rows[-1] += part
        room -= cells
        rows, room = rows << "", width if ends
      end
      rows
    end

    # How many columns a text takes at most: a character that is not plain ASCII may take two.
    def self.cells(text : String) : Int32
      text.each_char.sum { |char| char.ascii? ? 1 : 2 }
    end

    # Each character as it is shown, and whether a line ends with it.
    private def self.written(text : String, & : String, Bool ->) : Nil
      before = '\n'
      characters = text.chars
      characters.each_with_index do |char, index|
        follows = characters[index + 1]?
        case
        when char == '\n'                                                                    then yield "\\n", !follows.nil?
        when char == '\\'                                                                    then yield "\\\\", false
        when hidden?(char), char == ' ' && (before.in?(' ', '\n') || follows.in?(nil, '\n')) then yield "\\u{#{char.ord.to_s(16)}}", false
        else                                                                                      yield char.to_s, false
        end
        before = char
      end
    end
  end
end
