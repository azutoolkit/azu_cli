require "crypto/subtle"
require "html"
require "http/server"
require "./deployment"
require "./questions"

module AzuCLI::Remote
  # Shows a deployment's dashboard to one browser on this machine: it adds the approval and a proof to each request, which
  # the browser never sees. Anybody on this machine can reach a port of it, and any web page can send a browser to one, so
  # the browser has to show a secret, and the request has to come from the dashboard itself.
  #
  # In edit mode (*questions*) the page may also ask for a change. All that does is to put a question to the person at the terminal.
  class Relay
    include HTTP::Handler

    # On top of the policy the app sends: the page talks to nobody but this relay.
    POLICY = "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; connect-src 'self'; " \
             "base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    TYPES = {"text/html", "application/json", "text/javascript", "application/javascript", "text/plain"}

    getter address : Socket::IPAddress { raise ArgumentError.new("The relay was not started") }
    # A name of its own, which only the browser with the link knows. A browser gives a cookie of `127.0.0.1` to every program that
    # listens on a port of it.
    @name = "azu-#{Random::Secure.hex(16)}.localhost"
    @ticket : String? = Random::Secure.urlsafe_base64(32)
    @cookie = Random::Secure.urlsafe_base64(32)

    @server : HTTP::Server?

    def initialize(@deployment : Deployment, @questions : Questions? = nil)
      @path = @deployment.introduction.path
    end

    # Opens the dashboard in the first browser that asks for it, and in no other.
    def link : String
      "#{origin}/open/#{@ticket}"
    end

    def origin : String
      "http://#{host}"
    end

    def host : String
      "#{@name}:#{address.port}"
    end

    def start : Nil
      server = @server = HTTP::Server.new([self] of HTTP::Handler)
      @address = server.bind_tcp("127.0.0.1", 0)
      bind_ipv6(server)
      spawn(name: "azu-relay") { server.listen }
    end

    # A browser may try `::1` for the name first. Somebody else must not answer there.
    private def bind_ipv6(server : HTTP::Server) : Nil
      server.bind_tcp("::1", address.port)
    rescue ex : Socket::Error
      raise ex if ex.os_error == Errno::EADDRINUSE # else this machine has no IPv6
    end

    def stop : Nil
      @server.try(&.close)
      @server = nil
    end

    def call(context : HTTP::Server::Context) : Nil
      headers = context.response.headers
      headers["Cache-Control"] = "no-store"
      headers["X-Content-Type-Options"] = "nosniff"
      headers["Referrer-Policy"] = "no-referrer"
      headers["Cross-Origin-Resource-Policy"] = "same-origin"
      headers["Content-Security-Policy"] = POLICY
      request = context.request
      # another name for this address is a page elsewhere that had its name point here
      return refuse(context, 421, "Use the address azu connect printed") unless request.headers["Host"]? == host
      if (questions = @questions) && request.method == "POST" && request.path == "#{@path}/changes"
        return put(context, questions)
      end
      return refuse(context, 405, "The dashboard is read-only") unless request.method == "GET"
      return open(context) if request.path.starts_with?("/open/")
      return refuse(context, 403, "Open the link azu connect printed") unless own?(request) && known?(request)
      return refuse(context, 404, "The remote dashboard has no such page") unless listed?(request.path)
      pass(context)
    end

    # A question of the page's own script: another site can send neither the header nor the cookie, and says where it is.
    private def put(context : HTTP::Server::Context, questions : Questions) : Nil
      request = context.request
      own = request.headers["Origin"]? == origin && request.headers["X-Requested-With"]? == "azu-dashboard" && own?(request) && known?(request)
      return answer(context, 403, {error: "foreign", message: "Ask from the dashboard that azu connect opened"}) unless own
      wanted = request.body.try { |body| IO::Sized.new(body, Questions::MAX_BODY).gets_to_end } || ""
      question = questions.ask(wanted)
      answer(context, 201, {id: question.change.id, title: question.change.title})
    rescue ex : Deployment::Refused
      answer(context, 409, {error: ex.code, message: ex.message})
    rescue IO::Error | OpenSSL::Error
      answer(context, 502, {error: "gone", message: "The app cannot be reached"})
    end

    private def answer(context : HTTP::Server::Context, status : Int32, said) : Nil
      context.response.status_code = status
      context.response.content_type = "application/json"
      said.to_json(context.response)
    end

    # The first browser with the link gets a cookie. The page then goes on by itself: a redirect would be the step of whatever
    # the link was opened from, and a browser keeps a strict cookie from it.
    private def open(context : HTTP::Server::Context) : Nil
      ticket = @ticket
      unless ticket && Crypto::Subtle.constant_time_compare(context.request.path.lchop("/open/"), ticket)
        return refuse(context, 403, "This link was used already. If that was not you, stop azu connect")
      end
      @ticket = nil
      context.response.cookies << HTTP::Cookie.new(cookie_name, @cookie, path: @path, http_only: true, samesite: HTTP::Cookie::SameSite::Strict)
      write_page(context, 200, "Opening the dashboard", %(<meta http-equiv="refresh" content="0;url=#{HTML.escape(@path)}">))
    end

    # Cookies do not know ports: two sessions need two names.
    private def cookie_name : String
      "azu_dashboard_#{address.port}"
    end

    private def known?(request : HTTP::Request) : Bool
      given = request.cookies[cookie_name]?.try(&.value) || return false
      Crypto::Subtle.constant_time_compare(given, @cookie)
    end

    # Whether the page itself asks, or the person who typed or opened the address.
    private def own?(request : HTTP::Request) : Bool
      origin = request.headers["Origin"]?
      return false unless origin.nil? || origin == self.origin
      request.headers.fetch("Sec-Fetch-Site", "none").in?("same-origin", "none")
    end

    private def listed?(path : String) : Bool
      return true if path == @path
      rest = path.lchop?("#{@path}/") || return false
      return true if @questions && rest.matches?(/\Achanges\/[0-9a-f]{32}\z/)
      rest.in?("errors.json", "traces.json", "catalog.json", "catalog/box", "catalog/box.json", "mermaid.js") ||
        rest.matches?(/\A(?:errors|traces)\/[A-Za-z0-9_.-]+\z/) && !rest.includes?("..")
    end

    private def pass(context : HTTP::Server::Context) : Nil
      document = context.request.headers["Sec-Fetch-Dest"]? == "document"
      answer = @deployment.page(context.request.resource, again: document)
      return over(context) if document && answer.status.in?(401, 409)
      type = answer.headers["Content-Type"]? || ""
      return refuse(context, 502, "The app sent something else than a page") unless type.partition(';')[0].strip.downcase.in?(TYPES)

      response = context.response
      response.status_code = answer.status
      response.content_type = type
      answer.headers.get?("Content-Security-Policy").try &.each { |policy| response.headers.add("Content-Security-Policy", policy) }
      response.write(answer.body)
    rescue ex : IO::Error | OpenSSL::Error
      refuse(context, 502, "The app cannot be reached: #{ex.message}")
    rescue Deployment::Refused
      over(context)
    end

    private def over(context : HTTP::Server::Context) : Nil
      refuse(context, 401, "The session has ended. Run azu connect again: the same approval works until its time is over")
    end

    private def refuse(context : HTTP::Server::Context, status : Int32, message : String) : Nil
      write_page(context, status, message)
    end

    private def write_page(context : HTTP::Server::Context, status : Int32, message : String, head : String = "") : Nil
      context.response.status_code = status
      context.response.content_type = "text/html; charset=utf-8"
      context.response << "<!DOCTYPE html><html lang=\"en\"><head><title>azu connect</title>" << head << "</head><body><p>" << HTML.escape(message) << "</p></body></html>"
    end
  end
end
