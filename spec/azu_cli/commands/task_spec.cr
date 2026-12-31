require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private PROJECT = {"src/blog.cr" => "puts 1\n", AzuCLI::Commands::Task::MODULE => ""}

private def run(args : Array(String), code = 0, prints = "") : {AzuCLI::Commands::Result, String, Array(String)}
  command = AzuCLI::Commands::Task.new
  seen = [] of String
  command.runner = AzuCLI::Commands::Task::Runner.new do |arguments, output|
    File.read(arguments[1]).should eq %(require "./src/blog.cr"\nexit Azu::AppTasks.main(ARGV)\n)
    seen = arguments[2..]
    output.puts prints
    code
  end
  result, output = run_command(command, args)
  {result, output, seen}
end

describe AzuCLI::Commands::Task do
  it "lists the tasks, and as a document with --json" do
    in_tmp_project(files: PROJECT) do
      result, output, seen = run([] of String, prints: "users:seed")
      result.exit_code.should eq 0
      output.should contain "users:seed"
      seen.should eq ["--", "--list"]
      run(["--json"])[2].should eq ["--", "--json"]
    end
  end

  it "passes the arguments on, also those that start with a dash" do
    in_tmp_project(files: PROJECT) do
      run(["users:seed", "count=10"])[2].should eq ["--", "users:seed", "count=10"]
      run(["accounts:adjust", "--", "-5"])[2].should eq ["--", "accounts:adjust", "-5"]
    end
  end

  it "answers 1 for a task that failed and 2 for a wrong call" do
    in_tmp_project(files: PROJECT) do
      run(["users:seed"], code: 1)[0].exit_code.should eq 1
      run(["users:sed"], code: 2)[0].exit_code.should eq 2
    end
  end

  it "says how to get tasks when azu has none, and starts nothing" do
    in_tmp_project(files: {"src/blog.cr" => ""}) do
      result, _, seen = run(["users:seed"])
      result.exit_code.should eq 1
      result.error.to_s.should contain "shards update azu"
      seen.should be_empty
    end
  end
end
