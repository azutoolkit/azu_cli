require "./dashboard_helpers"

private class Browser
  getter relay : AzuCLI::Remote::Relay
  getter listener : RemoteDashboard::Listener
  property cookie : String? = nil

  getter questions : AzuCLI::Remote::Questions?

  def initialize(@listener, edit = false)
    deployment = @listener.deployment
    key = AzuCLI::Remote::SessionKey.new
    deployment.start(edit ? "#{Base64.urlsafe_encode({jkt: key.thumbprint}.to_json, padding: false)}.x" : "secret-token", key)
    @questions = AzuCLI::Remote::Questions.new(deployment, "ana", "SHA256:#{"a" * 43}") if edit
    @listener.person_key = "SHA256:#{"a" * 43}"
    @relay = AzuCLI::Remote::Relay.new(deployment, @questions)
    @relay.start
  end

  # Asks for a change as the page's script does, but for *headers*.
  def change(**headers) : HTTP::Client::Response
    ask("/dev-dashboard/changes", "POST", **{Origin: relay.origin, X_Requested_With: "azu-dashboard", Sec_Fetch_Site: "same-origin"}.merge(headers))
  end

  def ask(path : String, method = "GET", **headers) : HTTP::Client::Response
    given = HTTP::Headers{"Host" => relay.host}
    cookie.try { |value| given["Cookie"] = value }
    headers.each { |name, value| given[name.to_s.tr("_", "-")] = value }
    HTTP::Client.exec(method, "http://#{relay.address}#{path}", given)
  end

  def open : HTTP::Client::Response
    ask(relay.link.lchop(relay.origin)).tap { |answer| @cookie = answer.headers["Set-Cookie"]?.try(&.partition(';')[0]) }
  end

  # How often the app was asked for a page.
  def pages : Int32
    listener.asked.count(&.path.starts_with?("/dev-dashboard"))
  end
end

private def with_browser(edit = false, & : Browser ->) : Nil
  RemoteDashboard.with_listener do |listener|
    browser = Browser.new(listener, edit)
    begin
      yield browser
    ensure
      browser.relay.stop
    end
  end
end

describe AzuCLI::Remote::Relay do
  it "shows the dashboard to the first browser that opens the link, and to no other" do
    with_browser do |browser|
      browser.ask("/dev-dashboard").status_code.should eq 403
      link = browser.relay.link
      opened = browser.open
      opened.status_code.should eq 200
      opened.headers["Set-Cookie"].downcase.should match /httponly.*samesite=strict|samesite=strict.*httponly/
      opened.headers["Set-Cookie"].downcase.should contain "path=/dev-dashboard"
      opened.body.should contain "url=/dev-dashboard"

      shown = browser.ask("/dev-dashboard", Sec_Fetch_Site: "same-origin")
      {shown.status_code, shown.body}.should eq({200, "<p>the dashboard</p>"})
      browser.ask(link.lchop(browser.relay.origin)).status_code.should eq 403
      browser.cookie = "#{browser.cookie.to_s.partition('=')[0]}=guess"
      browser.ask("/dev-dashboard").status_code.should eq 403
      browser.pages.should eq 1
    end
  end

  it "listens on this machine only, and under no other name" do
    with_browser do |browser|
      browser.relay.address.address.should eq "127.0.0.1"
      browser.open
      browser.relay.host.should match /\Aazu-[0-9a-f]{32}\.localhost:\d+\z/
      # a browser sends the cookie of a name to all its ports, so this one is not a name that others have
      {"attacker.example", "localhost", "127.0.0.1", "azu-0.localhost"}.each do |name|
        browser.ask("/dev-dashboard", Host: "#{name}:#{browser.relay.address.port}").status_code.should eq 421
      end
      browser.pages.should eq 0
    end
  end

  it "answers no other page, and changes nothing" do
    with_browser do |browser|
      browser.open
      {"cross-site", "same-site"}.each { |site| browser.ask("/dev-dashboard", Sec_Fetch_Site: site).status_code.should eq 403 }
      browser.ask("/dev-dashboard", Origin: "https://attacker.example").status_code.should eq 403
      {"POST", "DELETE", "PUT"}.each { |method| browser.ask("/dev-dashboard", method).status_code.should eq 405 }
      browser.pages.should eq 0
    end
  end

  it "asks the app only for the pages of the dashboard" do
    with_browser do |browser|
      browser.open
      {"", "/errors.json", "/errors/a1b2", "/errors/a1b2.json", "/traces/t-1", "/catalog/box?name=services/Orders", "/mermaid.js"}.each do |path|
        {path, browser.ask("/dev-dashboard#{path}").status_code}.should eq({path, 200})
      end
      asked = browser.pages
      {"/", "/session", "/revocations", "/.well-known/azu-dashboard", "/dev-dashboard/sql", "/dev-dashboard/settings", "/dev-dashboard/errors/../../session",
       "/dev-dashboard/errors/..", "/dev-dashboard/errors/%2e%2e%2fsession", "/dev-dashboard-other", "//attacker.example/dev-dashboard"}.each do |path|
        {path, browser.ask(path).status_code}.should eq({path, 404})
      end
      browser.pages.should eq asked
    end
  end

  it "passes on the page and its policy, and nothing else the app says" do
    with_browser do |browser|
      browser.open
      answer = browser.ask("/dev-dashboard")
      answer.headers["Set-Cookie"]?.should be_nil
      answer.headers.get("Content-Security-Policy").should eq [AzuCLI::Remote::Relay::POLICY, "script-src 'sha256-x'"]
      answer.headers["Cache-Control"].should eq "no-store"
      browser.listener.answer = ->(context : HTTP::Server::Context) { context.response.content_type = "application/x-sh"; context.response.print "rm"; nil }
      browser.ask("/dev-dashboard").status_code.should eq 502
      {answer.body, browser.ask("/dev-dashboard/x").body}.join.should_not contain "secret-token"
    end
  end

  it "opens the session again when a person asks for the page, not for a page that refreshes itself" do
    with_browser do |browser|
      browser.open
      sessions = -> { browser.listener.asked.count { |request| request.method == "POST" && request.path == "/session" } }
      browser.listener.answer = ->(context : HTTP::Server::Context) do
        context.response.content_type = "application/json"
        context.response.status_code = sessions.call > 1 ? 200 : 409
        context.response.print "{}"
        nil
      end
      browser.ask("/dev-dashboard").status_code.should eq 409
      sessions.call.should eq 1
      browser.ask("/dev-dashboard", Sec_Fetch_Dest: "document").status_code.should eq 200
      sessions.call.should eq 2
    end
  end

  it "says that the session is over, and that the app is gone" do
    with_browser do |browser|
      browser.open
      browser.listener.answer = ->(context : HTTP::Server::Context) { context.response.status_code = 401; context.response.content_type = "application/json"; context.response.print "{}"; nil }
      over = browser.ask("/dev-dashboard", Sec_Fetch_Dest: "document")
      {over.status_code, over.body.includes?("The session has ended")}.should eq({401, true})
      browser.listener.close
      browser.ask("/dev-dashboard").status_code.should eq 502
    end
  end

  it "puts a change that the page asks for to the person, and only that" do
    with_browser(edit: true) do |browser|
      browser.open
      asked = browser.change
      {asked.status_code, asked.body}.should eq({201, {id: RemoteDashboard::CHANGE, title: "Run the task users:unlock"}.to_json})
      browser.questions.try(&.asked.receive.change.title).should eq "Run the task users:unlock"

      again = browser.change
      {again.status_code, JSON.parse(again.body)["error"]}.should eq({409, "busy"})
      browser.questions.try(&.answered)
      browser.change.status_code.should eq 201
      # a page that asks without end leaves a moment to end it
      browser.questions.try(&.answered(no: true))
      browser.change.status_code.should eq 409

      browser.ask("/dev-dashboard/changes/#{RemoteDashboard::CHANGE}").status_code.should_not eq 404
      {"/dev-dashboard/changes/#{RemoteDashboard::CHANGE}/signature", "/dev-dashboard", "/session"}.each do |path|
        browser.ask(path, "POST", Origin: browser.relay.origin, X_Requested_With: "azu-dashboard").status_code.should eq 405
      end
      browser.ask("/dev-dashboard/changes/#{RemoteDashboard::CHANGE}", "DELETE").status_code.should eq 405
    end
  end

  it "takes no change from another page, or without edit mode" do
    with_browser(edit: true) do |browser|
      browser.change.status_code.should eq 403
      browser.open
      {
        browser.change(Origin: "https://attacker.example"), browser.change(Origin: "null"), browser.change(Sec_Fetch_Site: "same-site"),
        browser.change(X_Requested_With: "other"), browser.change(Cookie: "azu=guess"),
        browser.ask("/dev-dashboard/changes", "POST", X_Requested_With: "azu-dashboard"),
      }.each(&.status_code.should(eq 403))
      browser.pages.should eq 0
    end
    with_browser do |browser|
      browser.open
      browser.change.status_code.should eq 405
      browser.ask("/dev-dashboard/changes/#{RemoteDashboard::CHANGE}").status_code.should eq 404
      browser.pages.should eq 0
    end
  end

  {"url" => "https://other.example.com", "instance" => "web-2", "person" => "sam", "key" => "SHA256:#{"b" * 43}", "jkt" => "c" * 43, "app" => "Led\e[2Jger"}.each do |field, value|
    it "puts no document to the person whose #{field} is another" do
      with_browser(edit: true) do |browser|
        browser.open
        browser.listener.forged = {field => value}
        answer = browser.change
        {answer.status_code, JSON.parse(answer.body)["error"]}.should eq({409, "unreadable"})
        browser.listener.forged = {} of String => String
        browser.change.status_code.should eq 201
      end
    end
  end
end
