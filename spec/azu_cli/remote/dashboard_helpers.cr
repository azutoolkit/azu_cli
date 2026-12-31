require "../../spec_helper"
require "http/server"

# What the specs of `azu connect --dashboard` and `azu approve` share: SSH keys made by ssh-keygen, and a stand-in for the listener.
module RemoteDashboard
  KEYGEN = Process.find_executable("ssh-keygen")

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
        context.response.print({v: 1, url: TARGET, app: "Ledger", instance: "web-1", path: "/dev-dashboard", time: (Time.utc + ahead).to_unix, approval: approval, hints: {issuer: "https://auth.example.com"}}.to_json)
      when "/session"
        context.response.status_code = context.request.method == "POST" ? 201 : 204
        context.response.print({person: "ana", environment: "production", ends_at: (Time.utc + 1.second).to_rfc3339}.to_json) if context.request.method == "POST"
      when "/revocations"
        context.response.status_code = 204
      else
        answer.call(context)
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
