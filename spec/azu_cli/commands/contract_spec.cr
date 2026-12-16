require "../../spec_helper"

private def registry
  AzuCLI::CLI.new.registry
end

private def run_captured(args : Array(String)) : {Int32, String, String}
  code = -1
  capture = TestHelpers::TestSetup.with_captured_output { code = AzuCLI::CLI.new.run(args) }
  {code, capture.stdout, capture.stderr}
end

describe "the command contract" do
  registry.each do |name, command_class|
    it "azu #{name} --help prints its usage and options, and exits 0" do
      code, text, _ = run_captured([name, "--help"])
      code.should eq(0)
      text.should contain("Usage: azu #{command_class.new.name}")
      text.should contain("--help")
    end

    it "azu #{name} refuses an option it does not know with exit code 2" do
      code, text, err = run_captured([name, "--no-such-option"])
      code.should eq(2)
      text.should be_empty
      err.should contain("--no-such-option")
    end

    if command_class.new.json_option?
      it "azu #{name} --json answers a usage error with one JSON document on stdout" do
        code, text, _ = run_captured([name, "--no-such-option", "--json"])
        code.should eq(2)
        document = JSON.parse(text)
        document["ok"].as_bool.should be_false
        document["exit_code"].as_i.should eq(2)
        document["error"]["kind"].as_s.should eq("usage")
        document["error"]["message"].as_s.should contain("--no-such-option")
      end
    else
      it "azu #{name} does not pretend to answer --json" do
        run_captured([name, "--json"])[0].should eq(2)
      end
    end
  end

  it "answers a command that does not exist with exit code 2" do
    code, _, err = run_captured(["no-such-command"])
    code.should eq(2)
    err.should contain("Unknown command: no-such-command")
  end

  it "wraps what a command without a document of its own printed" do
    code, text, _ = run_captured(["init", "--json", "extra"])
    code.should eq(2)
    JSON.parse(text)["command"].as_s.should eq("init")
  end
end

describe AzuCLI::Commands::Catalog do
  it "lists every name the CLI answers to, once" do
    entries = AzuCLI::Commands::Catalog.entries
    names = entries.flat_map { |entry| [entry.name] + entry.aliases }
    names.sort.should eq(AzuCLI::CLI.new.command_names.sort)
    entries.find!(&.name.==("serve")).aliases.sort.should eq(%w[s server])
    entries.find!(&.name.==("generate")).aliases.should eq(%w[g])
  end

  it "gives each declared option its names, its value and what it does" do
    rollback = AzuCLI::Commands::Catalog.entries.find!(&.name.==("db:rollback"))
    steps = rollback.options.find!(&.names.includes?("--steps"))
    steps.names.should eq(["-s", "--steps"])
    steps.value.should eq("N")
    steps.description.should_not be_empty
    rollback.options.find!(&.names.includes?("--dry-run")).value.should be_nil
    rollback.json.should be_true
    AzuCLI::Commands::Catalog.entries.find!(&.name.==("serve")).json.should be_false
  end

  it "prints the catalog as one JSON document with --json" do
    code, text, _ = run_captured(["commands", "--json"])
    code.should eq(0)
    document = JSON.parse(text)
    document["v"].as_i.should eq(1)
    document["version"].as_s.should eq(AzuCLI::VERSION)
    document["exit_codes"]["2"].as_s.should contain("invalid usage")
    document["commands"].as_a.map(&.["name"].as_s).should contain("context")
    document["generators"].as_a.map(&.as_s).should contain("scaffold")
    document["field_types"].as_a.map(&.as_s).should contain("references")
    scaffold = document["generator_specs"].as_a.find!(&.["name"].as_s.==("scaffold"))
    scaffold["takes_name"].as_bool.should be_true
    scaffold["example"].as_s.should start_with("azu generate scaffold")
    document["generator_specs"].as_a.flat_map { |spec| [spec["name"].as_s] + spec["aliases"].as_a.map(&.as_s) }
      .sort.should eq(document["generators"].as_a.map(&.as_s).sort)
    document["commands"].as_a.each { |command| command["options"].as_a.should_not be_empty }
  end

  it "prints a line per command without --json" do
    code, text, _ = run_captured(["commands"])
    code.should eq(0)
    text.lines.size.should eq(AzuCLI::Commands::Catalog.entries.size)
    text.should match(/^db:migrate\s+\S/m)
  end
end
