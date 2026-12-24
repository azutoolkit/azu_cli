require "../../spec_helper"
require "../../support/fake_update_system"

# An installed azu in a prefix of its own, and the releases it can see.
private class Installation
  getter prefix : String
  getter system = FakeUpdateSystem.new
  getter output = IO::Memory.new

  def initialize
    @prefix = File.realpath(Dir.tempdir) + "/azu_update_#{Random::Secure.hex(6)}"
    FileUtils.mkdir_p(File.join(@prefix, "bin"))
    File.write(azu, "old azu", perm: 0o755)
  end

  def azu : String
    File.join(@prefix, "bin", "azu")
  end

  def manual : String
    File.join(@prefix, "share", "man", "man1", "azu.1.gz")
  end

  def update : AzuCLI::Commands::Result
    run([] of String)
  end

  def update(*args : String) : AzuCLI::Commands::Result
    run(args.to_a)
  end

  private def run(args : Array(String)) : AzuCLI::Commands::Result
    command = AzuCLI::Commands::Update.new
    command.system = @system
    command.executable = azu
    command.asset = FakeUpdateSystem::ASSET
    command.stdout = @output
    command.parse_args(args)
    command.preflight || command.execute
  end

  def untouched : Nil
    File.read(azu).should eq("old azu")
    Dir.children(File.join(@prefix, "bin")).should eq(["azu"])
  end
end

private def with_installation(&)
  installation = Installation.new
  yield installation
ensure
  FileUtils.rm_rf(installation.prefix) if installation
end

private CURRENT = AzuCLI::VERSION

describe AzuCLI::Commands::Update do
  it "replaces the installed azu with the latest release, and leaves nothing beside it" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.update.success?.should be_true
      File.read(azu.azu).should eq("new azu")
      File.info(azu.azu).permissions.value.should eq(0o755)
      Dir.children(File.join(azu.prefix, "bin")).should eq(["azu"])
      azu.output.to_s.should contain("azu 999.1.0 is installed (was #{CURRENT}): #{azu.azu}")
      azu.system.ran.should_not contain("git")
    end
  end

  it "replaces the file a symbolic link names, not the link" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      real = File.join(azu.prefix, "real-azu")
      File.rename(azu.azu, real)
      File.symlink(real, azu.azu)
      azu.update.success?.should be_true
      File.symlink?(azu.azu).should be_true
      File.read(real).should eq("new azu")
    end
  end

  it "updates the man page only where one is installed" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.update
      File.exists?(azu.manual).should be_false

      FileUtils.mkdir_p(File.dirname(azu.manual))
      File.write(azu.manual, "old manual")
      azu.update.success?.should be_true
      Compress::Gzip::Reader.open(azu.manual, &.gets_to_end).should eq("new manual")
    end
  end

  it "does nothing when the installed azu is the latest, or newer than it" do
    with_installation do |azu|
      azu.system.latest = CURRENT
      azu.update.success?.should be_true
      azu.output.to_s.should contain("azu #{CURRENT} is the latest release")
      azu.system.latest = "0.0.1"
      azu.update.success?.should be_true
      azu.system.ran.uniq.should eq(["curl"])
      azu.untouched
    end
  end

  it "installs the same version again with --force" do
    with_installation do |azu|
      azu.system.latest = CURRENT
      azu.system.publish(CURRENT)
      azu.update("--force").success?.should be_true
      File.read(azu.azu).should eq("new azu")
    end
  end

  it "says what --check finds and changes nothing" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.update("--check").success?.should be_true
      azu.output.to_s.should eq("azu 999.1.0 is available (you have #{CURRENT}). Run: azu update\n")
      azu.untouched
    end
  end

  it "installs an older release named with --version, without asking for the latest" do
    with_installation do |azu|
      azu.system.publish("0.0.9")
      azu.system.announces = "0.0.9"
      azu.update("--version", "v0.0.9").success?.should be_true
      azu.output.to_s.should contain("azu 0.0.9 is installed")
      azu.system.ran.count("curl").should eq(2) # the checksums and the archive
    end
  end

  it "refuses a version that is not one with exit code 2" do
    with_installation do |azu|
      azu.update("--version", "../../evil").exit_code.should eq(2)
      azu.update("--version=latest").exit_code.should eq(2)
      azu.update("now").exit_code.should eq(2)
      azu.system.ran.should be_empty
    end
  end

  it "never installs, or works around, a file that does not match its checksum" do
    with_installation do |azu|
      azu.system.publish("999.1.0", sum: "f" * 64)
      result = azu.update
      result.exit_code.should eq(1)
      result.error.should contain("does not match its checksum")
      azu.system.ran.should eq(["curl", "curl", "curl"])
      azu.untouched
    end
  end

  it "keeps the installed azu when the new one is another version" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.system.announces = "999.0.0"
      result = azu.update
      result.exit_code.should eq(1)
      result.error.should contain("999.0.0, not 999.1.0")
      azu.untouched
    end
  end

  it "keeps the installed azu when the download breaks, and does not build instead" do
    {"SHA256SUMS", FakeUpdateSystem::ASSET}.each do |name|
      with_installation do |azu|
        azu.system.publish("999.1.0")
        azu.system.broken = name
        result = azu.update
        result.exit_code.should eq(1)
        result.error.should contain("connection reset")
        azu.system.ran.should_not contain("git")
        azu.untouched
      end
    end
  end

  it "builds from source when the release has no binary, or none that starts here" do
    with_installation do |azu|
      azu.update.success?.should be_true
      File.read(azu.azu).should eq("built azu")
      azu.output.to_s.should contain("v999.1.0 has no binaries. Building it from source")
    end
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.system.starts = false
      azu.update.success?.should be_true
      File.read(azu.azu).should eq("built azu")
      Dir.children(File.join(azu.prefix, "bin")).should eq(["azu"])
    end
  end

  it "builds from source with --source without looking for a binary" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.update("--source").success?.should be_true
      File.read(azu.azu).should eq("built azu")
      azu.system.ran.count("curl").should eq(1)
    end
  end

  it "names the tools a build misses" do
    with_installation do |azu|
      azu.system.tools = %w[curl tar git]
      result = azu.update
      result.exit_code.should eq(1)
      result.error.should contain("needs crystal, shards")
      azu.untouched
    end
  end

  it "says when curl is missing" do
    with_installation do |azu|
      azu.system.tools = [] of String
      azu.update.error.should contain("curl was not found")
      azu.untouched
    end
  end

  it "leaves a source checkout to its owner" do
    with_installation do |azu|
      File.write(File.join(azu.prefix, "shard.yml"), "name: azu_cli\nversion: 0.1.0\n")
      result = azu.update
      result.exit_code.should eq(1)
      result.error.should contain("git pull && shards install && make build")
      azu.system.ran.should eq(["curl"]) # asked for the latest, downloaded nothing
      azu.untouched
    end
  end

  it "asks for sudo before it downloads anything" do
    pending!("root can write everywhere") if LibC.getuid == 0
    with_installation do |azu|
      File.chmod(File.join(azu.prefix, "bin"), 0o555)
      result = azu.update("--force")
      result.exit_code.should eq(1)
      result.error.should contain("Run: sudo #{azu.azu} update --force")
      azu.system.ran.should eq(["curl"])
      File.chmod(File.join(azu.prefix, "bin"), 0o755)
      azu.untouched
    end
  end

  it "answers with one JSON document" do
    with_installation do |azu|
      azu.system.publish("999.1.0")
      azu.update("--check", "--json")
      document = JSON.parse(azu.output.to_s)
      document["update_available"].as_bool.should be_true
      document["updated"].as_bool.should be_false
      document["latest"].as_s.should eq("999.1.0")

      azu.output.clear
      azu.update("--json")
      document = JSON.parse(azu.output.to_s)
      document["updated"].as_bool.should be_true
      document["method"].as_s.should eq("binary")
      document["path"].as_s.should eq(azu.azu)
    end
  end
end
