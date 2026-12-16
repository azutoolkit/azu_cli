require "../../spec_helper"

private def parsed(*args : String) : AzuCLI::Commands::Test
  AzuCLI::Commands::Test.new.tap(&.parse_args(args.to_a))
end

private def parsed : AzuCLI::Commands::Test
  AzuCLI::Commands::Test.new.tap(&.parse_args([] of String))
end

describe AzuCLI::Commands::Test do
  it "runs the whole suite without arguments" do
    parsed.test_args.should eq(["spec"])
  end

  it "passes --filter as --example and never as a path" do
    command = parsed("--filter", "User")

    command.paths.should be_empty
    command.test_args.should eq(["spec", "--example", "User"])
  end

  it "accepts -f and --filter=TEXT" do
    parsed("-f", "User").test_args.should eq(["spec", "--example", "User"])
    parsed("--filter=User").test_args.should eq(["spec", "--example", "User"])
  end

  it "runs every spec path it is given" do
    command = parsed("spec/models", "spec/endpoints/posts_spec.cr", "--verbose")

    command.test_args.should eq(["spec", "spec/models", "spec/endpoints/posts_spec.cr", "--verbose"])
  end

  it "reads --watch" do
    parsed("-w").watch.should be_true
    parsed.watch.should be_false
  end

  it "refuses an option it does not know, with exit code 2" do
    result = parsed("--paralel").preflight.should_not be_nil

    result.success?.should be_false
    result.exit_code.should eq(2)
    result.error.should contain("--paralel")
  end

  it "answers --help without running the specs" do
    output = IO::Memory.new
    command = AzuCLI::Commands::Test.new
    command.stdout = output
    command.parse_args(["--help"])

    command.preflight.should_not be_nil
    output.to_s.should contain("Usage: azu test [options] [spec paths]")
    output.to_s.should contain("--filter TEXT")
  end
end
