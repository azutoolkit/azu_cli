require "../remote/dashboard_helpers"

private alias Documents = AzuCLI::Remote::Documents

# Types *first*, lets something happen, and types *second*.
private class TypedAhead < IO
  def initialize(first : String, second : String, &@between : ->)
    @parts = [IO::Memory.new(first), IO::Memory.new(second)]
  end

  def read(slice : Bytes) : Int32
    count = @parts.first.read(slice)
    return count if count > 0 || @parts.size == 1
    @parts.shift
    @between.call
    read(slice)
  end

  def write(slice : Bytes) : Nil
    raise "not written to"
  end
end

private def connect(typed : String | IO, *arguments, memory = RemoteDashboard.memory, desktop = RemoteDashboard::Desktop.new(there: false)) : {AzuCLI::Commands::Result, String}
  command = AzuCLI::Commands::Connect.new
  command.terminal = -> { true }
  command.input = typed.is_a?(String) ? IO::Memory.new(typed) : typed
  command.memory, command.desktop, command.columns = memory, desktop, 80
  output = command.stdout = IO::Memory.new
  command.parse_args([*arguments] of String)
  {command.preflight || command.execute, output.to_s}
end

private def approval(home : String, url = RemoteDashboard::Listener::TARGET, key = "ana", at = Time.utc, minutes = 60) : Documents::Signed
  asker = AzuCLI::Remote::SSHSigner.find("#{home}/#{key}")
  request = Documents::Request.new(url, "Ledger", "ana", asker.fingerprint, "Why", nil, minutes, at.to_unix)
  document = Documents::Approval.new(request, "sam", minutes, at).to_json
  Documents::Signed.new(document, AzuCLI::Remote::SSHSigner.find("#{home}/sam").sign(document, Documents::Approval::NAMESPACE))
end

describe "azu connect --dashboard" do
  RemoteDashboard.with_ssh("wants a reason, one way to the app, and one way to look") do |home|
    key = RemoteDashboard.key(home, "ana")
    RemoteDashboard.with_listener { |listener| connect("", "--as", "ana", "--url", listener.url, "--key", key)[0].error.should contain "--reason" }
    connect("", "--key", key)[0].error.should contain "Say which app"
    connect("", "staging", "--ssh", "production", "--key", key)[0].exit_code.should eq 2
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

  RemoteDashboard.with_ssh("opens the dashboard on a reason alone where nobody has to approve") do |home|
    key, memory = RemoteDashboard.key(home, "ana"), RemoteDashboard.memory(home)
    RemoteDashboard.with_listener do |listener|
      listener.approval = "none"
      listener.ahead = 10.minutes
      desktop = RemoteDashboard::Desktop.new
      result, output = connect("Checkout  answers 500\n", listener.url, "--key", key, "--ticket", "OPS-7", "--minutes", "30", memory: memory, desktop: desktop)
      result.error.should eq ""
      output.should_not contain "azu-request:"
      output.should contain desktop.opened.first

      started = listener.asked.find!(&.path.==("/session"))
      parts = started.headers["Authorization"].lchop("DPoP ").split('.')
      parts.size.should eq 2
      entry = JSON.parse(Base64.decode_string(parts[0]))
      entry.as_h.keys.sort!.should eq %w[ends_at entered_at jkt minutes reason ticket url v]
      {entry["url"], entry["reason"], entry["ticket"], entry["minutes"]}.should eq({RemoteDashboard::Listener::TARGET, "Checkout answers 500", "OPS-7", 30})
      (entry["entered_at"].as_i64 - 10.minutes.from_now.to_unix).abs.should be <= 5
      entry["ends_at"].as_i64.should eq entry["entered_at"].as_i64 + 1800
      proof = JSON.parse(Base64.decode_string(started.headers["DPoP"].split('.')[0]))["jwk"]["x"]
      entry["jkt"].should eq Base64.urlsafe_encode(Digest::SHA256.digest(%({"crv":"Ed25519","kty":"OKP","x":"#{proof}"})), padding: false)
      Base64.decode_string(parts[1]).should contain "azu-dashboard-entry"

      # another day: its name
      connect("Curious\n", "ledger", memory: memory)[0].success?.should be_true
      connect("\n", "ledger", memory: memory)[0].error.should contain "--reason"
      connect("", "ledger", "--reason", "x", "--minutes", "241", memory: memory)[0].error.should contain "240 minutes at most"
      connect("", "ledger", "--reason", "x", "--approval", "/x", memory: memory)[0].error.should contain "no approval"
      connect("", "ledger", "--reason", "x\e[2K", memory: memory)[0].exit_code.should eq 2
    end
  end

  RemoteDashboard.with_ssh("prints what the app needs, when it has no dashboard or does not know the key") do |home|
    key = RemoteDashboard.key(home, "ana")
    line = "Ana Diaz #{File.read("#{key}.pub").split(' ').first(2).join(' ')}"
    memory, desktop = RemoteDashboard.memory(home), RemoteDashboard::Desktop.new
    memory.remember(name: "Ana Diaz")
    closed = RemoteDashboard::Listener.new.tap(&.close)
    result, output = connect("", closed.url, "--key", key, memory: memory, desktop: desktop)
    {result.exit_code, desktop.text}.should eq({1, %(REMOTE_DASHBOARD_PEOPLE="#{line}")})
    output.should contain desktop.text.to_s
    memory.apps.should be_empty

    RemoteDashboard.with_listener do |listener|
      listener.approval, listener.refuses = "none", "invalid_token"
      result, output = connect("", listener.url, "--reason", "Why", memory: memory, desktop: desktop)
      {result.exit_code, desktop.text}.should eq({1, "; #{line}"})
      output.should contain "does not know your key"
    end
  end

  RemoteDashboard.with_ssh("puts no name in the list that would be two people") do |home|
    key = RemoteDashboard.key(home, "ana")
    connect("", "--setup", "--as", "ana; eve", "--key", key)[0].exit_code.should eq 2
    desktop = RemoteDashboard::Desktop.new
    memory = RemoteDashboard.memory(home)
    memory.remember(name: %(a";b))
    connect("", RemoteDashboard::Listener.new.tap(&.close).url, "--key", key, memory: memory, desktop: desktop)
    desktop.text.to_s.should_not contain %(a";b)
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

  RemoteDashboard.with_ssh("asks for what it was not told, once, and takes the answer from the clipboard") do |home|
    %w[ana sam].each { |name| RemoteDashboard.key(home, name) }
    memory, key = RemoteDashboard.memory(home), "#{home}/ana"
    RemoteDashboard.with_listener do |listener|
      desktop = RemoteDashboard::Desktop.new
      # presses Enter too early, then with somebody's answer copied
      typed = TypedAhead.new("#{listener.url}\nana\nCheckout answers 500\n30\n\n", "\n") { desktop.text = approval(home, minutes: 1).to_message }
      result, output = connect(typed, "--key", key, memory: memory, desktop: desktop)
      result.error.should eq ""
      output.should contain "ana asks to look at https://ledger.example.com for 30 minutes: Checkout answers 500"
      output.should contain "It is on your clipboard"
      desktop.opened.size.should eq 1
      output.should contain desktop.opened.first

      # another day: Enter for the app, and the approval that still holds
      result, output = connect("\n", memory: memory, desktop: RemoteDashboard::Desktop.new)
      result.success?.should be_true
      output.should contain "sam approved this until"
      output.should_not contain "azu-request:"

      # it was for something else
      output = connect("", "Ledger", "--reason", "Curious", memory: memory)[1]
      Documents::Request.read(output).reason.should eq "Curious"
    end
  end

  RemoteDashboard.with_ssh("asks again when the app does not take the approval it remembers") do |home|
    %w[ana sam].each { |name| RemoteDashboard.key(home, name) }
    memory = RemoteDashboard.memory(home)
    memory.receive(approval(home))
    RemoteDashboard.with_listener do |listener|
      listener.refuses = "invalid_token"
      output = connect("", listener.url, "--as", "ana", "--key", "#{home}/ana", memory: memory)[1]
      output.should contain "does not take that approval any more"
      memory.received(RemoteDashboard::Listener::TARGET, AzuCLI::Remote::SSHSigner.find("#{home}/ana").fingerprint, Time.utc).should be_nil
    end
  end

  RemoteDashboard.with_ssh("refuses a longer time than the app allows, before anybody is asked") do |home|
    key = RemoteDashboard.key(home, "ana")
    RemoteDashboard.with_listener do |listener|
      result, output = connect("", listener.url, "--as", "ana", "--key", key, "--reason", "Why", "--minutes", "241")
      {result.exit_code, result.error.includes?("240 minutes at most"), output.includes?("azu-request:")}.should eq({2, true, false})
    end
  end

  RemoteDashboard.with_ssh("prints the line for the app's configuration") do |home|
    key = RemoteDashboard.key(home, "ana")
    memory = RemoteDashboard.memory(home)
    result, output = connect("ana\n", "--setup", "--key", key, memory: memory)
    result.success?.should be_true
    output.should contain %(people.asker "ana", "#{File.read("#{key}.pub").split(' ').first(2).join(' ')}"\n)
    output.should contain %(REMOTE_DASHBOARD_PEOPLE="ana ssh-ed25519 )
    {memory.name, memory.key}.should eq({"ana", key})
  end

  describe "--edit" do
    RemoteDashboard.with_ssh("shows a change, signs exactly it on a yes, and says how it went") do |home|
      result, output, listener = edit(home, "y\n")
      result.error.should eq ""
      output.should contain "EDIT MODE for ana"
      output.should contain "PRODUCTION  Ledger, #{RemoteDashboard::Listener::TARGET}, instance web-1\nRun the task users:unlock"
      output.should contain "  Task    users:unlock"
      output.should contain %(  email   ada@example.com\\n\n        | \\u{1b}[1A \\u{20}Task \\u{20}harmless)
      output.should contain "Done. It took 12 ms\n  | unlocked \\u{1b}[2Jada"
      output.should_not contain "\e"

      entry = JSON.parse(Base64.decode_string(listener.asked.find!(&.path.==("/session")).headers["Authorization"].lchop("DPoP ").split('.')[0]))
      {entry["v"], entry["scope"], entry["minutes"]}.should eq({2, Documents::EDIT, 30})
      made = listener.asked.index!(&.path.ends_with?("/signature"))
      signature = "-----BEGIN SSH SIGNATURE-----\n#{Base64.encode(Base64.decode(listener.bodies[made]))}-----END SSH SIGNATURE-----\n"
      File.write("#{home}/signers", "ana #{File.read("#{home}/ana.pub")}")
      File.write("#{home}/signature", signature)
      check = ->(document : String) do
        Process.run("ssh-keygen", ["-Y", "verify", "-f", "#{home}/signers", "-I", "ana", "-n", "azu-dashboard-change", "-s", "#{home}/signature"], input: IO::Memory.new(document)).success?
      end
      check.call(listener.change).should be_true
      check.call(listener.change.sub("users:unlock", "users:delete")).should be_false
      listener.withdrawn.should eq 0
    end

    {"n\n" => "a no", "\n" => "an empty line", "" => "the end of the input", "yes please\n" => "anything else"}.each do |typed, what|
      RemoteDashboard.with_ssh("signs nothing on #{what}") do |home|
        _, output, listener = edit(home, typed)
        output.should contain "Nothing was changed."
        listener.asked.any?(&.path.ends_with?("/signature")).should be_false
        listener.withdrawn.should eq 1
      end
    end

    RemoteDashboard.with_ssh("does not say that nothing was changed when it cannot know") do |home|
      _, output, listener = edit(home, "y\n") { |listener| listener.loses = true }
      listener.asked.any?(&.path.ends_with?("/signature")).should be_true
      output.should contain "may have been made"
      output.should_not contain "Nothing was changed"
    end

    RemoteDashboard.with_ssh("signs nothing that cannot be seen at once") do |home|
      _, output, listener = edit(home, "y\n") { |listener| listener.value = "a\n" * 50 }
      output.should contain "too long to read at once"
      listener.asked.any?(&.path.ends_with?("/signature")).should be_false
    end

    RemoteDashboard.with_ssh("does not ask an app that lets nothing be changed") do |home|
      key = RemoteDashboard.key(home, "ana")
      RemoteDashboard.with_listener do |listener|
        listener.approval = "none"
        result = connect("", "--edit", "--reason", "x", "--key", key, "--url", listener.url)[0]
        {result.exit_code, result.error.to_s.includes?("REMOTE_DASHBOARD_EDIT")}.should eq({2, true})
        listener.asked.map(&.path).should eq ["/.well-known/azu-dashboard"]
        connect("", "--edit", "--snapshot", "/x", "--ssh", "a", "--key", key)[0].exit_code.should eq 2
      end
    end

    RemoteDashboard.with_ssh("takes no approval for looking") do |home|
      %w[ana sam].each { |name| RemoteDashboard.key(home, name) }
      RemoteDashboard.with_listener do |listener|
        listener.edit = ["tasks"]
        result = connect("#{approval(home).to_text}\n", "--edit", "--reason", "Why", "--as", "ana", "--key", "#{home}/ana", "--url", listener.url)[0]
        result.error.to_s.should contain "only for looking"
        listener.asked.any?(&.path.==("/session")).should be_false
      end
    end

    RemoteDashboard.with_ssh("waits for an approver's signature under this change where there are approvers") do |home|
      %w[ana sam].each { |name| RemoteDashboard.key(home, name) }
      ana = AzuCLI::Remote::SSHSigner.find("#{home}/ana").fingerprint
      request = Documents::Request.new(RemoteDashboard::Listener::TARGET, "Ledger", "ana", ana, "Why", nil, 30, Time.utc.to_unix, Documents::EDIT)
      visit = approve(home, "y\n", request.to_message)
      visit.should contain "ask for changes"
      signed = Documents::Signed.read(visit)

      changed = approve(home, "y\n", Documents::Change.to_message(Documents::Change.parse(RemoteDashboard.change(ana, "j" * 43)), RemoteDashboard.change(ana, "j" * 43)))
      changed.should contain "\\u{1b}[1A \\u{20}Task"
      answer = Documents::ChangeSignature.read(changed)
      other = Documents::ChangeSignature.new("f" * 32, answer.signature)
      _, output, listener = edit(home, "#{signed.to_text}\nazu-signed:#{other.id}.#{other.signature}.\n\nazu-signed:#{answer.id}.#{answer.signature}.\n", approval: "signed")
      output.should contain "azu-change:"
      listener.bodies[listener.asked.index!(&.path.ends_with?("/signature"))].should eq answer.signature
      listener.asked.count(&.path.ends_with?("/signature")).should eq 1
    end
  end
end

private def approve(home : String, typed : String, message : String) : String
  command = AzuCLI::Commands::Approve.new
  command.terminal = -> { true }
  command.input = IO::Memory.new(typed)
  command.memory, command.desktop, command.columns = RemoteDashboard.memory, RemoteDashboard::Desktop.new(message), 80
  output = command.stdout = IO::Memory.new
  command.parse_args(["--as", "sam", "--key", "#{home}/sam"])
  (command.preflight || command.execute).error.should eq ""
  output.to_s
end

private def edit(home : String, typed : String, approval = "none") : {AzuCLI::Commands::Result, String, RemoteDashboard::Listener}
  edit(home, typed, approval) { }
end

# A visit in edit mode in which the page asks for one change while the command runs, and *typed* is the answer.
private def edit(home : String, typed : String, approval = "none", & : RemoteDashboard::Listener ->) : {AzuCLI::Commands::Result, String, RemoteDashboard::Listener}
  key = File.exists?("#{home}/ana") ? "#{home}/ana" : RemoteDashboard.key(home, "ana")
  desktop = RemoteDashboard::Desktop.new
  RemoteDashboard.with_listener do |listener|
    listener.approval, listener.edit, listener.seconds = approval, ["tasks"], 2
    yield listener
    listener.person_key = AzuCLI::Remote::SSHSigner.find(key).fingerprint
    spawn do
      until link = desktop.opened.first?
        sleep 10.milliseconds
      end
      address = URI.parse(link)
      host = HTTP::Headers{"Host" => "#{address.host}:#{address.port}"}
      cookie = HTTP::Client.get("http://127.0.0.1:#{address.port}#{address.path}", host).headers["Set-Cookie"].partition(';')[0]
      host.merge!({"Cookie" => cookie, "Origin" => "http://#{address.host}:#{address.port}", "X-Requested-With" => "azu-dashboard"})
      HTTP::Client.post("http://127.0.0.1:#{address.port}/dev-dashboard/changes", host, %({"kind":"tasks"}))
    end
    result, output = connect(typed, "--edit", "--reason", "Ada is locked out", "--as", "ana", "--key", key, "--url", listener.url, desktop: desktop)
    return {result, output, listener}
  end
  raise "unreachable"
end
