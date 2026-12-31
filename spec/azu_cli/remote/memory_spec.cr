require "./dashboard_helpers"

private alias Memory = AzuCLI::Remote::Memory
private alias Documents = AzuCLI::Remote::Documents

private def app(url : String, name = "Ledger", ssh = "ledger") : Memory::App
  Memory::App.new(url, name, ssh, nil, 7070)
end

private def signed(at = Time.utc, minutes = 60) : Documents::Signed
  request = Documents::Request.new("https://ledger.example.com", "Ledger", "ana", "SHA256:abc", "Why", nil, minutes, at.to_unix)
  Documents::Signed.new(Documents::Approval.new(request, "sam", minutes, at).to_json, Bytes[1, 2])
end

describe AzuCLI::Remote::Memory do
  it "keeps its file for its owner only" do
    memory = RemoteDashboard.memory
    memory.remember(name: "ana")
    File.info(memory.path).permissions.value.should eq 0o600
    File.info(File.dirname(memory.path)).permissions.value.should eq 0o700
    Memory.new(memory.path).name.should eq "ana"
    Dir.children(File.dirname(memory.path)).size.should eq 1
  end

  it "starts empty when the file cannot be read, and goes on when it cannot be written" do
    memory = RemoteDashboard.memory
    Dir.mkdir_p(File.dirname(memory.path))
    File.write(memory.path, "{")
    {memory.name, memory.apps.size}.should eq({nil, 0})
    memory.remember(name: "ana")
    Memory.new(memory.path).name.should eq "ana"
    nowhere = Memory.new("/dev/null/x/dashboard.json")
    nowhere.remember(name: "ana")
    nowhere.name.should eq "ana"
  end

  it "knows the last apps, and shows none that would write on the terminal" do
    memory = RemoteDashboard.memory
    {app("https://a.example.com"), app("https://b.example.com", ssh: "b"), app("https://a.example.com"), app("https://c.example.com", "x\e[2J", "c")}.each { |one| memory.remember(one) }
    memory.apps.map(&.url).should eq ["https://a.example.com", "https://b.example.com"]
    {"ledger", "LEDGER", "a.example.com", "https://a.example.com"}.each { |text| memory.apps.first.called?(text).should be_true }
    memory.apps.first.called?("a").should be_false
  end

  it "forgets an approval when it is over" do
    memory = RemoteDashboard.memory
    memory.receive(signed(2.hours.ago))
    memory.received("https://ledger.example.com", "SHA256:abc", Time.utc).should be_nil
    memory.receive(good = signed)
    memory.received("https://ledger.example.com", "SHA256:abc", Time.utc).should eq good
    memory.received("https://ledger.example.com", "SHA256:other", Time.utc).should be_nil
    memory.received("https://other.example.com", "SHA256:abc", Time.utc).should be_nil
    memory.received("https://ledger.example.com", "SHA256:abc", 61.minutes.from_now).should be_nil
    File.read(memory.path).scan("azu-approval:").size.should eq 1
  end
end
