require "http/client"
require "json"
require "socket"
require "uri"
require "./documents"
require "./session_key"

module AzuCLI::Remote
  # The private listener of a deployed app (azu's `azu/dev/remote`), reached through a tunnel's socket or at an address.
  class Deployment
    WELL_KNOWN = "/.well-known/azu-dashboard"
    MAX_BODY   = 64 * 1024 * 1024
    QUIET      = 1.minute
    CLOSED     = "This HTTP::Client cannot be reconnected"
    # 2 is a deployment that lets the people on its list in without an approval.
    VERSIONS = 1..2

    # What the listener says of itself to everyone.
    struct Introduction
      include JSON::Serializable

      getter v : Int32
      # Names the deployment; approvals and proofs are for it.
      getter url : String
      getter app : String
      getter instance : String
      getter path : String
      getter time : Int64
      # `signed`, `oauth`, or `none` where nobody has to approve.
      getter approval : String
      getter hints : Hash(String, String)
      # What may be changed in edit mode; nothing in an app that says nothing of it.
      getter edit : Array(String) = [] of String

      # Whether it can be shown on a terminal and used as it is.
      def sound? : Bool
        url.matches?(Documents::ADDRESS) && instance.matches?(/\A[\w.-]{1,64}\z/) && path.matches?(/\A(?:\/[\w.-]+)+\z/) &&
          Documents.shown?(app, Documents::MAX_NAME) && Documents.shown?(approval, 20) && hints.values.all? { |hint| Documents.shown?(hint) } &&
          edit.all? { |kind| Documents.shown?(kind, 20) }
      end
    end

    # What `POST /session` answers.
    struct Started
      include JSON::Serializable

      getter person : String
      getter environment : String
      getter ends_at : Time

      def sound? : Bool
        Documents.shown?(person, Documents::MAX_NAME) && Documents.shown?(environment, Documents::MAX_NAME)
      end
    end

    # How a change goes.
    struct ChangeState
      include JSON::Serializable

      getter id : String
      # `waiting`, `running`, `done`, `failed`, `withdrawn` or `expired`.
      getter state : String
      getter message : String?
      getter output : String

      def running? : Bool
        state == "running"
      end
    end

    private record Prepared, document : String do
      include JSON::Serializable
    end

    record Answer, status : Int32, headers : HTTP::Headers, body : Bytes

    # The listener said no; *code* is its reason.
    class Refused < Exception
      getter code : String

      def initialize(@code : String, message : String)
        super(message)
      end
    end

    # Through a tunnel.
    def self.at(socket : String) : Deployment
      new -> do
        io = UNIXSocket.new(socket)
        io.read_timeout = io.write_timeout = 30.seconds
        HTTP::Client.new(io, "azu-dashboard")
      end
    end

    # Behind a VPN or a port-forward. Without TLS only on this machine.
    def self.at(address : URI) : Deployment
      host = address.host.presence
      plain = address.scheme == "http" && host.in?("127.0.0.1", "localhost", "[::1]")
      bare = address.path.in?("", "/") && address.query.nil? && address.userinfo.nil?
      raise ArgumentError.new("--url must be https://host:port, or http://127.0.0.1:port") unless host && bare && (plain || address.scheme == "https")
      new -> do
        client = HTTP::Client.new(address)
        client.connect_timeout = 10.seconds
        client.read_timeout = 30.seconds
        client
      end
    end

    getter introduction : Introduction { introduce }
    # How far the app's clock is ahead of this one.
    getter skew : Time::Span = Time::Span.zero

    @session : {String, SessionKey}?
    @asked : Time::Instant = Time.instant

    def initialize(@open : -> HTTP::Client)
    end

    # The time as the app sees it.
    def now : Time
      Time.utc + skew
    end

    # Starts the session *token* allows, whose requests *key* signs.
    def start(token : String, key : SessionKey) : Started
      @session = {token, key}
      started = Started.from_json(String.new(expect(ask("POST", "/session"), 201).body))
      started.sound? ? started : raise Refused.new("no_dashboard", "The app answered with something that cannot be shown")
    end

    def finish : Nil
      ask("DELETE", "/session") if @session
    ensure
      @session = nil
    end

    # Takes back the approval that *signed* names.
    def take_back(signed : String) : Nil
      expect(send("POST", "/revocations", HTTP::Headers.new, signed), 204)
    end

    # A page. The app ends a session that nobody asked anything of for a while, as when the browser's window was hidden; the
    # approval opens it again. One that ended while it was used was ended for a reason, and stays so unless *again*.
    def page(resource : String, again : Bool = false) : Answer
      quiet = Time.instant - @asked > QUIET
      answer = ask("GET", resource)
      return answer unless answer.status == 409 && (quiet || again)
      expect(ask("POST", "/session"), 201)
      ask("GET", resource)
    end

    # The document that says what *wanted*, a JSON text of the page, would change. Nothing is changed.
    def prepare(wanted : String) : String
      read(Prepared, expect(ask("POST", changes, wanted), 201)).document
    end

    # Makes the change that *signature* is for.
    def make(id : String, signature : String) : ChangeState
      read(ChangeState, expect(ask("POST", "#{changes}/#{id}/signature", signature), 200))
    end

    def change(id : String) : ChangeState
      read(ChangeState, expect(ask("GET", "#{changes}/#{id}"), 200))
    end

    def withdraw(id : String) : Nil
      ask("DELETE", "#{changes}/#{id}")
    end

    # The thumbprint of the session's key.
    def thumbprint : String?
      @session.try(&.[1].thumbprint)
    end

    private def changes : String
      "#{introduction.path}/changes"
    end

    private def read(type : T.class, answer : Answer) : T forall T
      T.from_json(String.new(answer.body))
    rescue JSON::ParseException
      raise Refused.new("no_dashboard", "The app answered with something else than a change")
    end

    # One request of the session, with its proof. *resource* may have a query.
    def ask(method : String, resource : String, body : String? = nil) : Answer
      token, key = @session || raise Refused.new("no_session", "There is no session")
      @asked = Time.instant
      headers = HTTP::Headers{"Authorization" => "DPoP #{token}"}
      headers["DPoP"] = key.proof(method, "#{introduction.url}/#{introduction.instance}#{resource.partition('?')[0]}", token, skew)
      send(method, resource, headers, body)
    end

    private def introduce : Introduction
      answer = send("GET", WELL_KNOWN, HTTP::Headers.new)
      found = Introduction.from_json(String.new(answer.body)) if answer.status == 200
      raise Refused.new("no_dashboard", "There is no remote dashboard here (#{answer.status})") unless found
      raise Refused.new("version", "The app speaks version #{found.v} of the remote dashboard; update azu") unless found.v.in?(VERSIONS)
      raise Refused.new("no_dashboard", "The app says things of itself that cannot be shown") unless found.sound?
      @skew = Time.unix(found.time) - Time.utc if (Time.unix(found.time) - Time.utc).abs > 2.seconds
      found
    rescue JSON::ParseException
      raise Refused.new("no_dashboard", "What answers here is no remote dashboard of azu")
    rescue IO::Error
      raise Refused.new("nothing", "Nothing answers there")
    end

    private def expect(answer : Answer, status : Int32) : Answer
      return answer if answer.status == status
      said = JSON.parse(String.new(answer.body)) rescue JSON::Any.new(nil)
      fields = said.as_h? || {} of String => JSON::Any
      code = fields["error"]?.try(&.as_s?) || "http_#{answer.status}"
      raise Refused.new(code, Documents.plain(fields["message"]?.try(&.as_s?) || "The app answered #{answer.status}"))
    end

    private def send(method : String, resource : String, headers : HTTP::Headers, body : String? = nil) : Answer
      client = @open.call
      client.exec(method, resource, headers, body) do |response|
        kept = IO::Memory.new
        response.body_io?.try { |sent| IO.copy(sent, kept, MAX_BODY + 1) } # a 204 has none
        raise IO::Error.new("The answer is too large") if kept.size > MAX_BODY
        Answer.new(response.status_code, response.headers, kept.to_slice)
      end
    rescue ex
      # a client that was given its socket says with no class of its own that the other side closed it
      raise ex.message == CLOSED ? IO::EOFError.new("The app closed the connection") : ex
    ensure
      client.try(&.close)
    end
  end
end
