require "../../spec_helper"
require "file_utils"

private def in_temp_dir(&)
  dir = File.tempname("azu-feature-spec")
  Dir.mkdir_p(dir)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Generate::Feature do
  it "defines a flag, with a percentage when one is given" do
    AzuCLI::Generate::Feature.new("new_checkout").definition.should eq("Azu::Features.define :new_checkout")
    AzuCLI::Generate::Feature.new("NewCheckout").name.should eq("new_checkout")
    AzuCLI::Generate::Feature.new("beta", 10).definition.should eq("Azu::Features.define :beta, percentage: 10")
    AzuCLI::Generate::Feature.new("beta").variable.should eq("FEATURE_BETA")
  end

  it "refuses names and percentages that are not valid" do
    ["new checkout", "1st", "a-b", "", %(x, default: system("id")), "../x"].each do |name|
      expect_raises(ArgumentError, /not a feature name/) { AzuCLI::Generate::Feature.new(name) }
    end
    expect_raises(ArgumentError, /0 to 100/) { AzuCLI::Generate::Feature.new("beta", 101) }
  end

  it "writes the initializer for the first flag and adds a line for the next" do
    in_temp_dir do |dir|
      AzuCLI::Generate::Feature.new("new_checkout").render(dir).should eq("src/initializers/features.cr")
      AzuCLI::Generate::Feature.new("beta", 25).render(dir)
      source = File.read(File.join(dir, "src/initializers/features.cr"))
      source.scan(%(require "azu/features")).size.should eq 1
      source.should end_with("Azu::Features.define :new_checkout\nAzu::Features.define :beta, percentage: 25\n")
    end
  end

  it "refuses a flag the initializer already defines, and keeps the file as it was" do
    in_temp_dir do |dir|
      AzuCLI::Generate::Feature.new("beta").render(dir)
      before = File.read(File.join(dir, "src/initializers/features.cr"))
      expect_raises(ArgumentError, /already defined/) { AzuCLI::Generate::Feature.new("beta", 5).render(dir) }
      File.read(File.join(dir, "src/initializers/features.cr")).should eq(before)
      AzuCLI::Generate::Feature.new("beta_two").render(dir)
    end
  end
end
