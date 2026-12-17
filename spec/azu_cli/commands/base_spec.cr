require "../../spec_helper"
require "../../support/test_helpers"

# A command with one option of each shape.
class BaseSpecCommand < AzuCLI::Commands::Base
  getter output = "out.txt"
  getter? verbose = false
  getter level = 1

  def initialize
    super("sample", "A command for the base class specs")
  end

  protected def usage_arguments : String
    "<file> [options]"
  end

  protected def options(parser : OptionParser) : Nil
    parser.on("-o FILE", "--output FILE", "Where to write") { |file| @output = file }
    parser.on("-v", "--verbose", "Say more") { @verbose = true }
    parser.on("--level N", "A number from 1 to 3") do |value|
      level = value.to_i?
      raise ArgumentError.new("--level needs a number from 1 to 3, not '#{value}'") unless level && 1 <= level <= 3
      @level = level
    end
  end

  protected def help_notes : String
    "Exit codes: 0 done, 2 usage."
  end

  def examples : Array(String)
    ["azu sample notes.txt --level 2"]
  end

  def execute : AzuCLI::Commands::Result
    success("ran with #{positional.join(",")}")
  end
end

private def parsed(*args : String) : BaseSpecCommand
  BaseSpecCommand.new.tap(&.parse_args(args.to_a.map(&.as(String))))
end

describe AzuCLI::Commands::Base do
  describe "#parse_args" do
    it "reads long, short and equals-style options, and keeps the other arguments in order" do
      command = parsed("first", "--output", "a.txt", "-v", "second", "--level=3")

      command.output.should eq("a.txt")
      command.verbose?.should be_true
      command.level.should eq(3)
      command.positional.should eq(["first", "second"])
      command.args.should eq(["first", "second"])
      command.get_args.should eq(["first", "--output", "a.txt", "-v", "second", "--level=3"])
      command.preflight.should be_nil
    end

    it "keeps the defaults when nothing is given" do
      command = BaseSpecCommand.new.tap(&.parse_args([] of String))
      command.output.should eq("out.txt")
      command.verbose?.should be_false
      command.positional.should be_empty
      command.preflight.should be_nil
    end

    it "treats everything after -- as an argument" do
      parsed("--", "--verbose").positional.should eq(["--verbose"])
    end

    it "forgets the problem of an earlier parse" do
      command = parsed("--nope")
      command.preflight.not_nil!.exit_code.should eq(2)
      command.parse_args(["fine"])
      command.preflight.should be_nil
    end
  end

  describe "#preflight" do
    it "answers an option the command does not declare with exit code 2 and the way to the help" do
      result = parsed("--nope").preflight.not_nil!
      result.exit_code.should eq(2)
      result.error.should contain("--nope")
      result.error.should contain("azu sample --help")
    end

    it "answers a missing value and a refused value with exit code 2" do
      parsed("--output").preflight.not_nil!.exit_code.should eq(2)
      result = parsed("--level", "9").preflight.not_nil!
      result.exit_code.should eq(2)
      result.error.should contain("--level needs a number from 1 to 3, not '9'")
    end

    it "prints the generated help for --help and -h, and does not report a problem" do
      {"--help", "-h"}.each do |flag|
        command = BaseSpecCommand.new
        command.stdout = output = IO::Memory.new
        command.parse_args([flag])

        command.preflight.not_nil!.success?.should be_true
        text = output.to_s
        text.should contain("Usage: azu sample <file> [options]")
        text.should contain("-o FILE, --output FILE")
        text.should contain("--json")
        text.should contain("Exit codes: 0 done, 2 usage.")
        text.should contain("azu sample notes.txt --level 2")
      end
    end
  end

  describe "#declared_options" do
    it "lists the command's options and the ones every command has" do
      names = BaseSpecCommand.new.declared_options.flat_map(&.names)
      names.should eq(["-o", "--output", "-v", "--verbose", "--level", "--json", "--ui", "-h", "--help"])
      BaseSpecCommand.new.declared_options.first.value.should eq("FILE")
    end
  end

  describe "#value_option" do
    it "gives the value as written, an empty string without one and nil when absent" do
      parsed("--ui", "plain").value_option("ui").should eq("plain")
      parsed("--ui=json").value_option("ui").should eq("json")
      parsed("--output").value_option("output").should eq("")
      parsed("x").value_option("output").should be_nil
      parsed("-o", "b.txt").value_option("output", "o").should eq("b.txt")
    end
  end

  describe "results" do
    it "is 0 for success, 1 for an error and 2 for a usage error" do
      command = BaseSpecCommand.new
      command.success("done").exit_code.should eq(0)
      command.success("done").message.should eq("done")
      command.usage_error("bad").exit_code.should eq(2)
      capture = TestHelpers::TestSetup.with_captured_output do
        result = command.error("broke")
        result.exit_code.should eq(1)
        result.error.should eq("broke")
        result.reported?.should be_true
      end
      capture.stderr.should contain("broke")
    end
  end
end
