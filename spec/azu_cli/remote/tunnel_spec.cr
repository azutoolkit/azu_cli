require "./dashboard_helpers"

describe AzuCLI::Remote::Tunnel do
  it "asks ssh for one port and nothing else" do
    tunnel = AzuCLI::Remote::Tunnel.new("ops@production", 7070)
    arguments = tunnel.arguments
    arguments[0, 4].should eq ["-N", "-T", "-L", "#{tunnel.socket}:127.0.0.1:7070"]
    {"StrictHostKeyChecking=yes", "ExitOnForwardFailure=yes", "ForwardAgent=no", "ControlPath=none", "RemoteCommand=none"}.each { |option| arguments.should contain option }
    arguments.last(2).should eq ["--", "ops@production"]
    {"-oProxyCommand=x", "a b", "a;b", "", "a@b@c"}.each { |host| expect_raises(ArgumentError) { AzuCLI::Remote::Tunnel.new(host, 7070) } }
  end

  it "says that ssh ended, and leaves nothing behind" do
    tunnel = AzuCLI::Remote::Tunnel.new("production", 7070, "false")
    expect_raises(IO::Error, /did not connect/) { tunnel.start }
    File.info(File.dirname(tunnel.socket)).permissions.value.should eq 0o700
    tunnel.stop
    Dir.exists?(File.dirname(tunnel.socket)).should be_false
  end
end
