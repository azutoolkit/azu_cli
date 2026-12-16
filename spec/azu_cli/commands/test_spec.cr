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

  describe AzuCLI::Commands::Test::Run do
    it "reads the counts and the failing examples from what crystal spec printed" do
      output = <<-TEXT
        .F.*

        Failures:

          1) Post is published
             Failure/Error: post.published?.should be_true

        Finished in 1.2 seconds
        4 examples, 1 failures, 0 errors, 1 pending

        Failed examples:

        crystal spec spec/models/post_spec.cr:12 # Post is published
        TEXT
      run = AzuCLI::Commands::Test::Run.from(output, 1, 1.234)

      document = JSON.parse(run.to_json)
      document["v"].as_i.should eq(1)
      document["ok"].as_bool.should be_false
      document["exit_code"].as_i.should eq(1)
      document["compiled"].as_bool.should be_true
      document["examples"].as_i.should eq(4)
      document["failures"].as_i.should eq(1)
      document["errors"].as_i.should eq(0)
      document["pending"].as_i.should eq(1)
      document["duration_seconds"].as_f.should eq(1.23)
      document["failed"].as_a.size.should eq(1)
      document["failed"][0]["file"].as_s.should eq("spec/models/post_spec.cr")
      document["failed"][0]["line"].as_i.should eq(12)
      document["failed"][0]["description"].as_s.should eq("Post is published")
    end

    it "reads a green run, colored or not" do
      run = AzuCLI::Commands::Test::Run.from("..\n\e[32m1 example, 0 failures, 0 errors, 0 pending\e[0m\n", 0, 0.5)
      document = JSON.parse(run.to_json)
      document["ok"].as_bool.should be_true
      document["examples"].as_i.should eq(1)
      document["failed"].as_a.should be_empty
    end

    it "says the specs did not compile when there is no summary" do
      run = AzuCLI::Commands::Test::Run.from("", 1, 3.0)
      document = JSON.parse(run.to_json)
      document["ok"].as_bool.should be_false
      document["compiled"].as_bool.should be_false
      document["examples"].as_i.should eq(0)
    end
  end

  it "refuses --watch with --json, with exit code 2" do
    result = parsed("--watch", "--json").execute
    result.exit_code.should eq(2)
    result.error.should contain("--watch")
  end
end
