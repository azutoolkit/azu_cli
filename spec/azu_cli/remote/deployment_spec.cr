require "./dashboard_helpers"

private alias Deployment = AzuCLI::Remote::Deployment

describe AzuCLI::Remote::Deployment do
  it "goes without TLS only to this machine" do
    {"http://127.0.0.1:7070", "http://localhost:7070", "http://[::1]:7070", "https://10.0.0.5:7070", "https://ledger.internal"}.each { |url| Deployment.at(URI.parse(url)) }
    {"http://10.0.0.5:7070", "http://127.0.0.1.example.com", "https://user@ledger.internal", "https://ledger.internal/x", "https://ledger.internal?a=1", "ftp://127.0.0.1", "ledger"}.each do |url|
      expect_raises(ArgumentError, /--url must be/) { Deployment.at(URI.parse(url)) }
    end
  end

  it "signs for the deployment and the instance it talks to, by their clock" do
    RemoteDashboard.with_listener do |listener|
      listener.ahead = 1.hour
      deployment = listener.deployment
      deployment.introduction.app.should eq "Ledger"
      deployment.start("token", AzuCLI::Remote::SessionKey.new).person.should eq "ana"
      deployment.ask("GET", "/dev-dashboard?tab=sql").status.should eq 200
      request = listener.asked.last
      request.headers["Authorization"].should eq "DPoP token"
      claims = JSON.parse(Base64.decode_string(request.headers["DPoP"].split('.')[1]))
      claims["htu"].should eq "https://ledger.example.com/web-1/dev-dashboard"
      claims["iat"].as_i64.should be_close(1.hour.from_now.to_unix, 5)

      deployment.finish
      listener.asked.last.method.should eq "DELETE"
      expect_raises(Deployment::Refused, /no session/) { deployment.ask("GET", "/dev-dashboard") }
    end
  end

  it "says that nothing answers, also through a tunnel whose other end is closed" do
    path = File.tempname("azu-spec", ".sock")
    tunnel = UNIXServer.new(path)
    spawn { tunnel.accept?.try(&.close) }
    error = expect_raises(Deployment::Refused) { Deployment.at(path).introduction }
    error.code.should eq "nothing"
    spawn { tunnel.accept?.try(&.close) }
    expect_raises(IO::Error) { Deployment.at(path).take_back("x") }
  ensure
    tunnel.try(&.close)
  end

  it "shows nothing of the app that would write on the terminal" do
    RemoteDashboard.with_listener do |listener|
      listener.answer = ->(context : HTTP::Server::Context) { nil }
      listener.approval = "signed\e[2J"
      expect_raises(Deployment::Refused, /cannot be shown/) { listener.deployment.introduction }
      AzuCLI::Remote::Documents.plain("busy\e[2J\u{202E}").should eq "busy?[2J?"
    end
  end

  it "says why it was refused, and what is no dashboard" do
    RemoteDashboard.with_listener do |listener|
      listener.deployment.take_back("x")
      deployment = Deployment.new(-> { HTTP::Client.new(listener.address.address, listener.address.port).tap(&.before_request { |request| request.path = "/other" }) })
      expect_raises(Deployment::Refused, /no remote dashboard/) { deployment.introduction }
    end
  end
end
