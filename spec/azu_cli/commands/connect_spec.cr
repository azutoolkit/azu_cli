require "../remote/dashboard_helpers"

private alias Documents = AzuCLI::Remote::Documents

private def connect(typed : String, *arguments) : {AzuCLI::Commands::Result, String}
  command = AzuCLI::Commands::Connect.new
  command.terminal = -> { true }
  command.input = IO::Memory.new(typed)
  output = command.stdout = IO::Memory.new
  command.parse_args(arguments.to_a)
  {command.preflight || command.execute, output.to_s}
end

private def approval(home : String, url = RemoteDashboard::Listener::TARGET, key = "ana", at = Time.utc) : Documents::Signed
  asker = AzuCLI::Remote::SSHSigner.find("#{home}/#{key}")
  request = Documents::Request.new(url, "Ledger", "ana", asker.fingerprint, "Why", nil, 60, at.to_unix)
  document = Documents::Approval.new(request, "sam", 60, at).to_json
  Documents::Signed.new(document, AzuCLI::Remote::SSHSigner.find("#{home}/sam").sign(document, Documents::Approval::NAMESPACE))
end

describe "azu connect --dashboard" do
  RemoteDashboard.with_ssh("wants a reason, one way to the app, and one way to look") do |home|
    key = RemoteDashboard.key(home, "ana")
    connect("", "--dashboard", "--ssh", "production", "--key", key)[0].error.should contain "--reason"
    connect("", "--dashboard", "--reason", "x", "--key", key)[0].exit_code.should eq 2
    connect("", "--dashboard", "--reason", "x", "--key", key, "--ssh", "a", "--url", "http://127.0.0.1:1")[0].exit_code.should eq 2
    connect("", "--dashboard", "--reason", "x", "--key", key, "--ssh", "a", "--snapshot", "/x")[0].exit_code.should eq 2
    connect("", "--dashboard", "--reason", "x", "--key", key, "--url", "http://10.0.0.5:7070")[0].exit_code.should eq 2
  end

  RemoteDashboard.with_ssh("prints a request, takes the answer, and opens a link until the time is over") do |home|
    %w[ana sam].each { |name| RemoteDashboard.key(home, name) }
    RemoteDashboard.with_listener do |listener|
      answer = approval(home)
      result, output = connect("#{answer.to_text}\n", "--dashboard", "--reason", "Why", "--as", "ana", "--key", "#{home}/ana", "--url", listener.url)
      result.success?.should be_true
      Documents::Request.read(output).key.should eq AzuCLI::Remote::SSHSigner.find("#{home}/ana").fingerprint
      output.should match %r(Open http://azu-[0-9a-f]{32}\.localhost:\d+/open/[\w-]{43}\n)

      started = listener.asked.find!(&.path.==("/session"))
      token = started.headers["Authorization"].lchop("DPoP ").split('.')
      token.size.should eq 4
      token[0, 2].join('.').should eq answer.to_token
      session = JSON.parse(Base64.decode_string(token[2]))
      session["approval"].should eq answer.id
      key = JSON.parse(Base64.decode_string(started.headers["DPoP"].split('.')[0]))["jwk"]["x"]
      session["jkt"].should eq Base64.urlsafe_encode(Digest::SHA256.digest(%({"crv":"Ed25519","kty":"OKP","x":"#{key}"})), padding: false)
      listener.asked.last.method.should eq "DELETE"
    end
  end

  RemoteDashboard.with_ssh("says what is wrong with an approval before the app is asked") do |home|
    %w[ana sam eve].each { |name| RemoteDashboard.key(home, name) }
    RemoteDashboard.with_listener do |listener|
      {approval(home, url: "https://other.example.com") => "This approval is for", approval(home, key: "eve") => "for the key", approval(home, at: 2.hours.ago) => "ended"}.each do |answer, message|
        result, _ = connect("#{answer.to_text}\n\n", "--dashboard", "--reason", "Why", "--as", "ana", "--key", "#{home}/ana", "--url", listener.url)
        {result.exit_code, result.error.includes?(message)}.should eq({2, true})
      end
      listener.asked.map(&.path).uniq!.should eq ["/.well-known/azu-dashboard"]
      listener.approval = "oauth"
      connect("", "--dashboard", "--reason", "Why", "--as", "ana", "--key", "#{home}/ana", "--url", listener.url)[0].error.should contain "OAuth"
    end
  end
end
