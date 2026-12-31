require "../remote/dashboard_helpers"

private alias Documents = AzuCLI::Remote::Documents

private def request_of(key : String, asked_at = Time.utc, minutes = 60) : Documents::Request
  Documents::Request.new("https://ledger.example.com", "Ledger", "ana", AzuCLI::Remote::SSHSigner.find(key).fingerprint, "Checkout answers 500", "OPS-7", minutes, asked_at.to_unix)
end

private def approve(typed : String, *arguments, memory = RemoteDashboard.memory, desktop = RemoteDashboard::Desktop.new(there: false)) : {AzuCLI::Commands::Result, String}
  command = AzuCLI::Commands::Approve.new
  command.terminal = -> { true }
  command.input = IO::Memory.new(typed)
  command.memory, command.desktop = memory, desktop
  output = command.stdout = IO::Memory.new
  command.parse_args([*arguments] of String)
  {command.preflight || command.execute, output.to_s}
end

describe AzuCLI::Commands::Approve do
  it "needs a person at a terminal" do
    command = AzuCLI::Commands::Approve.new
    command.terminal = -> { false }
    result = command.execute
    {result.exit_code, result.error.includes?("a person's decision")}.should eq({2, true})
    command.declared_options.flat_map(&.names).should_not contain "--yes"
  end

  RemoteDashboard.with_ssh("shows what is asked, and signs it after a yes") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    result, output = approve("#{request_of(ana).to_text}\ny\n", "--as", "sam", "--key", sam, "--minutes", "30")
    result.success?.should be_true
    {"ana", "SHA256:", "https://ledger.example.com", "Checkout answers 500", "OPS-7", "60"}.each { |part| output.should contain part }
    signed = Documents::Signed.read(output)
    {signed.approval.approver, signed.approval.person, signed.approval.minutes, signed.approval.reason}.should eq({"sam", "ana", 30, "Checkout answers 500"})
    (signed.approval.ends_at - signed.approval.approved_at).should eq 30 * 60
    String.new(signed.signature).should contain Documents::Approval::NAMESPACE
  end

  RemoteDashboard.with_ssh("names the deployment it signs for, and marks the words of the asker") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    fields = JSON.parse(request_of(ana).to_json).as_h
    fields = fields.merge({"app" => JSON::Any.new("Staging, https://staging.example.com"), "reason" => JSON::Any.new("x " * 40 + "Deployment https://staging.example.com")})
    output = approve("azu-request:#{Documents.encode(fields.to_json)}.\ny\n", "--as", "sam", "--key", sam)[1]
    output.lines.should contain "  Deployment  https://ledger.example.com"
    output.partition("Approved until")[0].lines.select(&.includes?("staging")).each(&.should(start_with("  > ")))
  end

  RemoteDashboard.with_ssh("signs nothing without a yes, for oneself, for longer, or for an old question") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    text = request_of(ana).to_text
    {
      "no"       => approve("#{text}\n\n", "--as", "sam", "--key", sam),
      "own"      => approve("#{text}\ny\n", "--as", "ana", "--key", ana),
      "longer"   => approve("#{text}\ny\n", "--as", "sam", "--key", sam, "--minutes", "61"),
      "old"      => approve("#{request_of(ana, 5.hours.ago).to_text}\ny\n", "--as", "sam", "--key", sam),
      "no text"  => approve("hello\n\n", "--as", "sam", "--key", sam),
      "nothing"  => approve("", "--as", "sam", "--key", sam),
      "0 for it" => approve("#{text}\ny\n", "--as", "sam", "--key", sam, "--minutes", "0"),
    }.each { |what, (result, output)| {what, result.success?, output.includes?(Documents::Approval::PREFIX)}.should eq({what, false, false}) }
  end

  RemoteDashboard.with_ssh("takes an approval back at the app") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    approval = Documents::Signed.read(approve("#{request_of(ana).to_text}\ny\n", "--as", "sam", "--key", sam)[1])
    RemoteDashboard.with_listener do |listener|
      result, output = approve("#{approval.to_text}\ny\n", "--revoke", "--key", sam, "--url", listener.url)
      {result.success?, output.includes?("web-1")}.should eq({true, true})
      document, signature = listener.bodies.find!(&.presence).split('.').map { |part| Documents.bytes(part) }
      JSON.parse(String.new(document))["approval"].should eq approval.id
      String.new(signature).should contain Documents::REVOCATION
      approve("#{approval.to_text}\ny\n", "--revoke", "--key", sam)[0].exit_code.should eq 2
    end
  end

  RemoteDashboard.with_ssh("takes the request from the clipboard, a shorter time as the answer, and leaves its own there") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    memory, desktop = RemoteDashboard.memory(home), RemoteDashboard::Desktop.new(request_of(ana).to_message)
    result, _ = approve("sam\n20\n", "--key", sam, memory: memory, desktop: desktop)
    result.success?.should be_true
    message = desktop.text.to_s
    message.should start_with "sam lets ana look at https://ledger.example.com for 20 minutes"
    Documents::Signed.read(message).approval.minutes.should eq 20

    # the name and the key are known now, and the clipboard has no request
    result, output = approve("#{request_of(ana).to_message}\ny\n", memory: memory, desktop: RemoteDashboard::Desktop.new("a shopping list"))
    result.success?.should be_true
    output.should_not contain "shopping"
    {"61", "0", "-5", "yes please", ""}.each do |answer|
      desktop = RemoteDashboard::Desktop.new(request_of(ana).to_message)
      {answer, approve("#{answer}\n", memory: memory, desktop: desktop)[0].success?}.should eq({answer, false})
    end
  end

  RemoteDashboard.with_ssh("lists what was approved here, to take it back") do |home|
    ana, sam = RemoteDashboard.key(home, "ana"), RemoteDashboard.key(home, "sam")
    memory = RemoteDashboard.memory(home)
    text = approve("#{request_of(ana).to_text}\ny\n", "--as", "sam", "--key", sam, memory: memory)[1]
    RemoteDashboard.with_listener do |listener|
      result, _ = approve("1\ny\n", "--revoke", listener.url, memory: memory)
      result.success?.should be_true
      document = Documents.decode(listener.bodies.find!(&.presence).split('.')[0])
      JSON.parse(document)["approval"].should eq Documents::Signed.read(text).id
      memory.given.should be_empty
    end
  end
end
