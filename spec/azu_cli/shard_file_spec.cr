require "../spec_helper"
require "../../src/azu_cli/shard_file"

private def with_shard(text : String, &)
  path = File.tempname("shard", ".yml")
  File.write(path, text)
  begin
    yield path
  ensure
    File.delete?(path)
  end
end

describe AzuCLI::ShardFile do
  it "finds a dependency, and not a commented one" do
    with_shard("name: app\ndependencies:\n  azu:\n    github: azutoolkit/azu\n  # carbon:\n  #   github: luckyframework/carbon\n") do |path|
      AzuCLI::ShardFile.dependency?("azu", path).should be_true
      AzuCLI::ShardFile.dependency?("carbon", path).should be_false
    end
  end

  it "adds a dependency and keeps the rest of the file" do
    original = "name: app\n\n# what the app needs\ndependencies:\n  azu:\n    github: azutoolkit/azu\n\ndevelopment_dependencies:\n  ameba:\n    github: crystal-ameba/ameba\n"
    with_shard(original) do |path|
      AzuCLI::ShardFile.add_dependency("carbon", "luckyframework/carbon", "~> 0.6.1", path).should be_true

      parsed = YAML.parse(File.read(path))
      parsed["dependencies"]["carbon"]["version"].as_s.should eq("~> 0.6.1")
      parsed["dependencies"]["azu"]["github"].as_s.should eq("azutoolkit/azu")
      parsed["development_dependencies"]["ameba"]["github"].as_s.should eq("crystal-ameba/ameba")
      File.read(path).should contain("# what the app needs")
    end
  end

  it "adds nothing when the dependency is there" do
    with_shard("dependencies:\n  carbon:\n    github: luckyframework/carbon\n") do |path|
      before = File.read(path)
      AzuCLI::ShardFile.add_dependency("carbon", "luckyframework/carbon", "~> 0.6.1", path).should be_true
      File.read(path).should eq(before)
    end
  end

  it "refuses a file without a dependencies block, and a missing file" do
    with_shard("name: app\n") do |path|
      AzuCLI::ShardFile.add_dependency("carbon", "luckyframework/carbon", "~> 0.6.1", path).should be_false
      File.read(path).should eq("name: app\n")
    end
    AzuCLI::ShardFile.add_dependency("carbon", "luckyframework/carbon", "~> 0.6.1", "/nonexistent/shard.yml").should be_false
  end
end
