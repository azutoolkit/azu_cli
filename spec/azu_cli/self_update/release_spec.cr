require "../../spec_helper"

private alias Release = AzuCLI::SelfUpdate::Release

describe AzuCLI::SelfUpdate::Release do
  it "reads a version with or without the v of its tag, and nothing else" do
    Release.parse_version("v0.1.90").should eq("0.1.90")
    Release.parse_version("1.20.3").should eq("1.20.3")
    ["", "latest", "1.2", "1.2.3-rc1", "01.2.3", "1.2.3/../..", "--upload-pack=x", "1.2.3\n4.5.6"].each do |text|
      Release.parse_version(text).should be_nil
    end
  end

  it "finds the version in the address releases/latest leads to" do
    Release.version_from("https://github.com/azutoolkit/azu_cli/releases/tag/v0.1.83\n").should eq("0.1.83")
    Release.version_from("https://github.com/azutoolkit/azu_cli/releases").should be_nil
    Release.version_from("https://github.com.example.org/a/b/releases/tag/v9.9.9").should be_nil
    Release.version_from("").should be_nil
  end

  it "compares versions as numbers" do
    Release.newer?("0.1.100", "0.1.99").should be_true
    Release.newer?("0.1.9", "0.1.10").should be_false
    Release.newer?("0.1.9", "0.1.9").should be_false
  end

  it "takes the checksum of the file asked for" do
    sums = "#{"a" * 64}  azu-linux-arm64.tar.gz\n#{"B" * 64} *azu-linux-x86_64.tar.gz\nshort  broken.tar.gz\n"
    Release.checksum(sums, "azu-linux-arm64.tar.gz").should eq("a" * 64)
    Release.checksum(sums, "azu-linux-x86_64.tar.gz").should eq("b" * 64)
    Release.checksum(sums, "linux-arm64.tar.gz").should be_nil
    Release.checksum(sums, "broken.tar.gz").should be_nil
  end

  it "names the archive of this system as the release build does" do
    Release::PLATFORM_ASSET.to_s.should match(/\Aazu-(linux|darwin)-(x86_64|arm64)\.tar\.gz\z/)
  end
end
