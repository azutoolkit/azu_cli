require "./dashboard_helpers"

private alias Signer = AzuCLI::Remote::SSHSigner

describe AzuCLI::Remote::SSHSigner do
  RemoteDashboard.with_ssh("makes signatures that ssh-keygen accepts for the namespace and no other") do |home|
    signer = Signer.find(RemoteDashboard.key(home, "ana"))
    listed = IO::Memory.new
    Process.run("ssh-keygen", ["-l", "-f", "#{home}/ana.pub"], output: listed)
    listed.to_s.split[1].should eq signer.fingerprint

    File.write("#{home}/signature", "-----BEGIN SSH SIGNATURE-----\n#{Base64.encode(signer.sign("a text", "spec"))}-----END SSH SIGNATURE-----\n")
    File.write("#{home}/allowed", "ana #{File.read("#{home}/ana.pub")}")
    verify = ->(namespace : String, text : String) do
      Process.run("ssh-keygen", ["-Y", "verify", "-f", "#{home}/allowed", "-I", "ana", "-n", namespace, "-s", "#{home}/signature"], input: IO::Memory.new(text)).success?
    end
    {verify.call("spec", "a text"), verify.call("git", "a text"), verify.call("spec", "a text.")}.should eq({true, false, false})
  end

  RemoteDashboard.with_ssh("takes the hardware key of ~/.ssh first, then the plain one, and says what is missing") do |home|
    expect_raises(Signer::Failed, /ssh-keygen -t ed25519/) { Signer.find(nil, home) }
    Dir.mkdir("#{home}/.ssh")
    plain = RemoteDashboard.key("#{home}/.ssh", "id_ed25519")
    Signer.find(nil, home).path.should eq plain
    File.write("#{home}/.ssh/id_ed25519_sk.pub", File.read("#{plain}.pub"))
    # no private file beside it: the agent has it
    Signer.find(nil, home).path.should eq "#{home}/.ssh/id_ed25519_sk.pub"
    expect_raises(Signer::Failed, /There is no/) { Signer.find("#{home}/other") }
  end

  RemoteDashboard.with_ssh("refuses other kinds of keys, and says when nothing was signed") do |home|
    expect_raises(Signer::Failed, /Use an Ed25519 key/) { Signer.find(RemoteDashboard.key(home, "old", "rsa")) }
    path = RemoteDashboard.key(home, "ana")
    expect_raises(Signer::Failed, /not installed/) { Signer.find(path, executable: "#{home}/nothing").sign("a", "spec") }
    expect_raises(Signer::Failed, /did not sign/) { Signer.find(path, executable: "false").sign("a", "spec") }
  end
end
