require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Runs = AzuCLI::Runs

private RUN = {id: "run-2", name: "deploy", status: "running", actor: {id: "agent-7", agent: true, delegator: "ada"},
               steps: [{id: "build", state: "completed", attempts: 1, error: nil}, {id: "ship", state: "waiting", attempts: 0, error: nil}],
               waiting: {step: "ship", since: nil}, error: nil, started_at: 1_000_i64, closed_at: nil}

# Answers the runs script with one document per call and records each request.
private class FakeApp
  getter requests = [] of JSON::Any

  def initialize(@answers : Array(String), @code = 0)
  end

  def runner : Runs::Runner
    Runs::Runner.new do |_command, args, env|
      args[1].should contain "tmp_runs_"
      env = env.not_nil!
      @requests << JSON.parse(env[Runs::REQUEST].to_s)
      File.write(env[Runs::OUTPUT].to_s, @answers.shift? || %({"ok": false, "kind": "invalid", "error": "no answer"})) if @code.zero?
      {"Compiling\n", @code}
    end
  end
end

private PROJECT = {"src/blog.cr" => "puts 1\n", Runs::MODULE => ""}

private def run(command : AzuCLI::Commands::RunsCommand, app : FakeApp, args : Array(String)) : {AzuCLI::Commands::Result, String}
  command.runner = app.runner
  run_command(command, args)
end

private def approver(terminal : Bool, answer : String? = "y") : AzuCLI::Commands::RunsApprove
  command = AzuCLI::Commands::RunsApprove.new
  command.terminal = -> { terminal }
  command.answer = Proc(String?).new { answer }
  command
end

describe Runs do
  it "loads the app before azu/runs, acts as the operator and never reads stdin" do
    script = Runs.script("./src/blog.cr")
    script.index!(%(require "./src/blog.cr")).should be < script.index!(%(require "azu/runs"))
    script.should contain %(roles: ["operator"], auth_scheme: :cli)
    script.should contain "Azu::Runs.approve("
    script.should_not contain "STDIN"
    script.should_not contain "gets"
    Runs.operator.should start_with "cli:"
  end

  it "reads one run to a line a person reads, with the agent marked and the step it waits on" do
    line = Runs.line(JSON.parse(RUN.to_json), Time.unix_ms(1_000) + 90.seconds)
    line.should eq "run-2  deploy  running  agent-7 (agent)  waits on ship  1m ago"
    Runs.details(JSON.parse(RUN.to_json)).should contain "  ship  waiting  attempts 0"
  end

  it "turns a refusal into Refused with azu's message, and other output into Error" do
    expect_raises(Runs::Refused, "ada may not decide ship") { Runs.answer(%({"ok": false, "kind": "refused", "error": "ada may not decide ship"})) }
    expect_raises(Runs::Error, /not valid JSON/) { Runs.answer("nope") }
  end
end

describe AzuCLI::Commands::RunsList do
  it "lists the runs as lines, and as one document with --json" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([{ok: true, runs: [RUN]}.to_json, {ok: true, runs: [RUN]}.to_json])
      result, output = run(AzuCLI::Commands::RunsList.new, app, ["--status", "running", "--limit", "5"])
      result.exit_code.should eq 0
      output.should contain "run-2  deploy  running  agent-7 (agent)  waits on ship"
      app.requests[0]["action"].should eq "list"
      app.requests[0]["status"].should eq "running"
      app.requests[0]["limit"].should eq 5
      app.requests[0]["operator"].as_s.should start_with "cli:"

      result, output = run(AzuCLI::Commands::RunsList.new, app, ["--json"])
      document = JSON.parse(output)
      document["v"].should eq 1
      document["runs"][0]["id"].should eq "run-2"
      document["ok"]?.should be_nil
    end
  end

  it "refuses a state it does not know, and an azu without durable runs" do
    in_tmp_project(files: PROJECT) do
      result, _ = run(AzuCLI::Commands::RunsList.new, FakeApp.new([] of String), ["--status", "sleeping"])
      result.exit_code.should eq 2
    end
    in_tmp_project(files: {"src/blog.cr" => ""}) do
      app = FakeApp.new([] of String)
      result, _ = run(AzuCLI::Commands::RunsList.new, app, [] of String)
      result.exit_code.should eq 1
      result.error.should contain "azu 1.12.0"
      app.requests.should be_empty
    end
  end
end

describe AzuCLI::Commands::RunsShow do
  it "shows a run's steps, and fails for a run that does not exist" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([{ok: true, run: RUN}.to_json, %({"ok": false, "kind": "not_found", "error": "no run gone"})])
      result, output = run(AzuCLI::Commands::RunsShow.new, app, ["run-2"])
      result.exit_code.should eq 0
      output.should contain "  build  completed  attempts 1"

      result, _ = run(AzuCLI::Commands::RunsShow.new, app, ["gone"])
      result.exit_code.should eq 1
      result.error.should eq "no run gone"
      run(AzuCLI::Commands::RunsShow.new, app, ["a b"])[0].exit_code.should eq 2
    end
  end
end

describe AzuCLI::Commands::RunsCancel do
  it "asks first: without a terminal and without --yes it cancels nothing" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([] of String)
      result, _ = run(AzuCLI::Commands::RunsCancel.new, app, ["run-2"])
      result.exit_code.should eq 2
      app.requests.should be_empty
    end
  end

  it "shows the run with --dry-run and cancels with --yes" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([{ok: true, cancelled: false, run: RUN}.to_json, {ok: true, cancelled: true, run: RUN}.to_json])
      result, output = run(AzuCLI::Commands::RunsCancel.new, app, ["run-2", "--dry-run"])
      result.exit_code.should eq 0
      output.should contain "Nothing cancelled"
      app.requests[0]["dry_run"].should be_true

      result, output = run(AzuCLI::Commands::RunsCancel.new, app, ["run-2", "--yes", "--reason", "wrong branch"])
      result.exit_code.should eq 0
      output.should contain "Cancelled"
      app.requests[1]["dry_run"].should be_false
      app.requests[1]["reason"].should eq "wrong branch"
    end
  end
end

describe AzuCLI::Commands::RunsApprove do
  it "refuses without a terminal, and has no option that answers for a person" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([] of String)
      command = approver(terminal: false)
      command.runner = app.runner
      result, _ = run_command(command, ["run-2", "ship"])
      result.exit_code.should eq 2
      result.error.should contain AzuCLI::Commands::RunsApprove::REFUSAL
      {"--yes", "--force", "--json"}.each do |flag|
        run(approver(terminal: true), app, ["run-2", "ship", flag])[0].exit_code.should eq 2
      end
      app.requests.should be_empty
    end
  end

  it "shows the run, asks, and sends the decision only on a yes" do
    in_tmp_project(files: PROJECT) do
      decided = {ok: true, decision: {approve: true, by: "cli:ada", note: nil}, run: RUN}.to_json
      app = FakeApp.new([{ok: true, run: RUN}.to_json, decided, {ok: true, run: RUN}.to_json])
      result, output = run(approver(terminal: true, answer: "y"), app, ["run-2", "ship"])
      result.exit_code.should eq 0
      output.should contain "Approved ship of run run-2"
      app.requests.map(&.["action"]).should eq ["show", "approve"]
      app.requests[1]["approve"].should be_true
      app.requests[1]["step"].should eq "ship"

      result, _ = run(approver(terminal: true, answer: "n"), app, ["run-2", "ship"])
      result.exit_code.should eq 1
      app.requests.size.should eq 3 # shown, never decided
    end
  end

  it "declines with a note, and reports azu's refusal" do
    in_tmp_project(files: PROJECT) do
      app = FakeApp.new([{ok: true, run: RUN}.to_json, %({"ok": false, "kind": "refused", "error": "cli:ada may not decide ship of deploy"})])
      result, _ = run(approver(terminal: true), app, ["run-2", "ship", "--decline", "--note", "not today"])
      result.exit_code.should eq 1
      result.error.should eq "cli:ada may not decide ship of deploy"
      app.requests[1]["approve"].should be_false
      app.requests[1]["note"].should eq "not today"
    end
  end
end
