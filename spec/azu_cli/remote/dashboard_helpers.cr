require "../../spec_helper"
require "http/server"

# What the specs of `azu connect --dashboard` and `azu approve` share: SSH keys made by ssh-keygen, and a stand-in for the listener.
module RemoteDashboard
  KEYGEN = Process.find_executable("ssh-keygen")

  # A machine whose clipboard is a variable and whose browser only remembers.
  class Desktop < AzuCLI::Remote::Desktop
    property text : String?
    getter opened = [] of String

    def initialize(@text : String? = nil, @there = true)
      super({} of String => String)
    end

    def clipboard? : Bool
      @there
    end

    def copy(text : String) : Bool
      @text = text if @there
      @there
    end

    def paste : String?
      @text
    end

    def open(link : String) : Bool
      @opened << link
      @there
    end
  end

  # Nothing that a spec types is remembered in the home directory of whoever runs it.
  def self.memory(directory : String? = nil) : AzuCLI::Remote::Memory
    AzuCLI::Remote::Memory.new(File.join(directory || File.tempname("azu-spec-memory"), "dashboard.json"))
  end

  # An Ed25519 key pair of its own; the path is the private file's.
  def self.key(directory : String, name : String, kind = "ed25519") : String
    path = File.join(directory, name)
    Process.run("ssh-keygen", ["-q", "-t", kind, "-N", "", "-C", name, "-f", path]).success?.should be_true
    path
  end

  # An example that needs OpenSSH, in a directory of its own.
  macro with_ssh(what, &block)
    it {{ what }} do
      pending!("ssh-keygen is not installed") unless RemoteDashboard::KEYGEN
      directory = File.tempname("azu-spec-ssh")
      Dir.mkdir(directory, 0o700)
      begin
        {{ block.args.first }} = directory
        {{ block.body }}
      ensure
        FileUtils.rm_rf(directory)
      end
    end
  end

  class Listener
    TARGET = "https://ledger.example.com"

    getter asked = [] of HTTP::Request
    getter bodies = [] of String
    property approval = "signed"
    # What it lets be changed.
    property edit = [] of String
    # Puts something else into the document of a change than what is asked for.
    property forged = {} of String => String
    getter withdrawn = 0
    # What the page gives the task.
    property value = "ada@example.com\n\e[1A  Task  harmless"
    # Whether it takes a signature and then answers nothing that says how it went.
    property? loses = false
    property seconds = 1
    # The last document it wrote.
    getter change = ""
    # The error it answers to a new session, if any.
    property refuses : String?
    property ahead = Time::Span.zero
    property answer : Proc(HTTP::Server::Context, Nil) = ->(context : HTTP::Server::Context) do
      context.response.headers["Set-Cookie"] = "app=1"
      context.response.headers["Content-Security-Policy"] = "script-src 'sha256-x'"
      context.response.content_type = "text/html; charset=utf-8"
      context.response.print "<p>the dashboard</p>"
      nil
    end
    getter address : Socket::IPAddress
    @server : HTTP::Server

    def initialize
      @address = uninitialized Socket::IPAddress
      @server = HTTP::Server.new { |context| call(context) }
      @address = @server.bind_tcp("127.0.0.1", 0)
      spawn { @server.listen }
    end

    def deployment : AzuCLI::Remote::Deployment
      AzuCLI::Remote::Deployment.at(URI.parse(url))
    end

    def url : String
      "http://#{address}"
    end

    def close : Nil
      @server.close unless @server.closed?
    end

    private def call(context : HTTP::Server::Context) : Nil
      @asked << context.request
      @bodies << (context.request.body.try(&.gets_to_end) || "")
      case context.request.path
      when "/.well-known/azu-dashboard"
        context.response.print({v: approval == "none" ? 2 : 1, url: TARGET, app: "Ledger", instance: "web-1", path: "/dev-dashboard", time: (Time.utc + ahead).to_unix, approval: approval, edit: edit, hints: {issuer: "https://auth.example.com", max_minutes: "240", edit_minutes: "30"}}.to_json)
      when "/session"
        if code = refuses
          context.response.status_code = 401
          return context.response.print({error: code, message: "no"}.to_json)
        end
        context.response.status_code = context.request.method == "POST" ? 201 : 204
        context.response.print({person: "ana", environment: "production", ends_at: (Time.utc + seconds.seconds).to_rfc3339}.to_json) if context.request.method == "POST"
      when "/revocations"
        context.response.status_code = 204
      when "/dev-dashboard/changes"
        context.response.status_code = 201
        @change = document
        context.response.print({id: RemoteDashboard::CHANGE, title: "Run the task users:unlock", document: @change}.to_json)
      when "/dev-dashboard/changes/#{RemoteDashboard::CHANGE}"
        @withdrawn += 1 if context.request.method == "DELETE"
        context.response.print({id: RemoteDashboard::CHANGE, state: "withdrawn", output: ""}.to_json)
      when "/dev-dashboard/changes/#{RemoteDashboard::CHANGE}/signature"
        return context.response.status_code = 500 if loses?
        context.response.print({id: RemoteDashboard::CHANGE, state: "done", message: "It took 12 ms", output: "unlocked \e[2Jada\n"}.to_json)
      else
        answer.call(context)
      end
    end

    # The change of whoever started the session, as an app writes it.
    private def document : String
      parts = @asked.find!(&.path.==("/session")).headers["Authorization"].lchop("DPoP ").split('.')
      jkt = JSON.parse(Base64.decode_string(parts[-2]))["jkt"].as_s
      RemoteDashboard.change(person_key, jkt, forged, value)
    end

    # The fingerprint the app has for the person.
    property person_key = ""
  end

  CHANGE = "0123456789abcdef0123456789abcdef"

  def self.change(key : String, jkt : String, other = {} of String => String, value = "ada@example.com\n\e[1A  Task  harmless") : String
    fields = {"url" => Listener::TARGET, "app" => "Ledger", "environment" => "production", "instance" => "web-1", "person" => "ana", "key" => key,
              "session" => "s-1", "jkt" => jkt, "id" => CHANGE, "kind" => "tasks", "title" => "Run the task users:unlock", "reason" => "Ada is locked out"}
    now = Time.utc.to_unix
    JSON.build do |json|
      json.object do
        json.field "v", 1
        fields.merge(other).each { |name, value| json.field name, value }
        json.field "facts", [{"Task", "users:unlock"}, {"email", value}]
        json.field "ticket", nil
        json.field "asked_at", now
        json.field "ends_at", now + 120
      end
    end
  end

  def self.with_listener(& : Listener ->) : Nil
    listener = Listener.new
    yield listener
  ensure
    listener.try(&.close)
  end
end
