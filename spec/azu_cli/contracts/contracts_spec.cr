require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Contracts = AzuCLI::Contracts
private alias ContractsAccept = AzuCLI::Commands::ContractsAccept

private def entry(symbol : String, text : String, sha : String = text) : Contracts::Entry
  Contracts::Entry.new(symbol, "validate", text, sha)
end

# Answers the contracts script with `entries` and counts the calls.
private class FakeApp
  getter calls = 0

  def initialize(@entries : Array(Contracts::Entry), @code = 0)
  end

  def runner : Contracts::Runner
    Contracts::Runner.new do |_command, args, _env|
      @calls += 1
      args[1].should contain "tmp_contracts_"
      {"Compiling\n#{Contracts::MARKER}#{@entries.to_json}\n", @code}
    end
  end
end

private def accept(app : FakeApp, args : Array(String)) : {AzuCLI::Commands::Result, String}
  command = ContractsAccept.new
  command.runner = app.runner
  run_command(command, args)
end

private PROJECT = {"src/blog.cr" => "puts 1\n", Contracts::MODULE => ""}

describe Contracts do
  it "writes the lockfile azu writes, sorted, one entry per line, and reads it back" do
    document = Contracts.document([entry("B.y", "{size: 1}"), entry("A.x", "{presence: true}")])
    document.lines[0].should eq %({"v": 1, "entries": [)
    document.lines[1].should start_with %(  {"symbol":"A.x")
    document.lines[2].should start_with %(  {"symbol":"B.y")
    document.lines[3].should eq "]}"
    Contracts.parse_document(document).map(&.symbol).should eq ["A.x", "B.y"]
  end

  it "refuses a file that is not a lockfile" do
    expect_raises(Contracts::Error, /no "entries"/) { Contracts.parse_document(%({"v": 1})) }
    expect_raises(Contracts::Error, /not a contracts lockfile/) { Contracts.parse_document("nope") }
  end

  it "lists what was added, removed or changed, by its hash, in symbol order" do
    locked = [entry("A.x", "{size: 2..50}", "a"), entry("B.y", "{presence: true}", "b"), entry("C.z", "same", "c")]
    current = [entry("C.z", "same", "c"), entry("A.x", "{size: 1..500}", "a2"), entry("D.w", "{match: /@/}", "d")]
    changes = Contracts.changes(locked, current)

    changes.map { |change| {change.symbol, change.change} }.should eq [{"A.x", "changed"}, {"B.y", "removed"}, {"D.w", "added"}]
    changes[0].lines.should eq ["changed A.x", "  - {size: 2..50}", "  + {size: 1..500}"]
    changes[1].after.should be_nil
    changes[2].before.should be_nil
    Contracts.changes(locked, locked).should be_empty
  end

  it "finds the marker line among the application's log lines" do
    output = "booting\n#{Contracts::MARKER}[#{entry("A.x", "t").to_json}]\nbye\n"
    Contracts.parse(output).map(&.symbol).should eq ["A.x"]
    expect_raises(Contracts::Error, /did not report/) { Contracts.parse("booting\n") }
  end

  it "cuts a long text in the lines a person reads" do
    long = "x" * 500
    line = Contracts::Change.new("openapi", "openapi", "changed", long, "y").lines[1]
    line.size.should be < 250
    line.should contain "340 more characters"
  end

  it "reads the entries from the file the script writes, keeping them out of the output" do
    in_tmp_project(files: PROJECT) do
      runner = Contracts::Runner.new do |_command, _args, env|
        File.write(env.not_nil![Contracts::OUTPUT].to_s, [entry("A.x", "t")].to_json)
        {"Compiling\n", 0}
      end
      Contracts.current("./src/blog.cr", runner).map(&.symbol).should eq ["A.x"]
      Dir.children(".").none?(&.starts_with?("tmp_contracts_")).should be_true
    end
  end

  it "writes a script that requires the app before azu/contract" do
    script = Contracts.script("./src/blog.cr")
    script.index!(%(require "./src/blog.cr")).should be < script.index!(%(require "azu/contract"))
    script.should contain Contracts::MARKER
  end
end

describe ContractsAccept do
  current = [entry("Blog::SignUp.name", "{size: 2..50}")]

  it "writes the lockfile with --yes, and then has nothing to accept" do
    in_tmp_project(files: PROJECT) do
      result, output = accept(FakeApp.new(current), ["--yes", "--json"])
      result.exit_code.should eq 0
      answer = JSON.parse(output)
      answer["written"].should be_true
      answer["changes"][0]["change"].should eq "added"
      File.read(Contracts::FILE).should eq Contracts.document(current)

      result, output = accept(FakeApp.new(current), [] of String)
      result.exit_code.should eq 0
      output.should contain "is up to date"
    end
  end

  it "shows the changes and writes nothing with --dry-run" do
    in_tmp_project(files: PROJECT.merge({Contracts::FILE => Contracts.document([entry("Blog::SignUp.name", "{size: 2..50}", "old")])})) do
      looser = [entry("Blog::SignUp.name", "{size: 1..500}", "new")]
      result, output = accept(FakeApp.new(looser), ["--dry-run"])
      result.exit_code.should eq 0
      output.should contain "  - {size: 2..50}"
      output.should contain "  + {size: 1..500}"
      output.should contain "nothing written"
      Contracts.read.not_nil!.first.sha256.should eq "old"
    end
  end

  it "asks first: without a terminal and --yes it exits 2 and writes nothing" do
    in_tmp_project(files: PROJECT) do
      result, _output = accept(FakeApp.new(current), [] of String)
      result.exit_code.should eq 2
      File.exists?(Contracts::FILE).should be_false
    end
  end

  it "refuses when the installed azu cannot list contracts, or the app does not load" do
    in_tmp_project(files: {"src/blog.cr" => "puts 1\n"}) do
      app = FakeApp.new(current)
      result, _output = accept(app, ["--yes"])
      result.exit_code.should eq 1
      app.calls.should eq 0
    end
    in_tmp_project(files: PROJECT) do
      result, _output = accept(FakeApp.new(current, code: 1), ["--yes"])
      result.exit_code.should eq 1
      File.exists?(Contracts::FILE).should be_false
    end
  end
end
