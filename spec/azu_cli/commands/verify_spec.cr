require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Verify = AzuCLI::Commands::Verify

# What the tools print, captured from crystal 1.22.1 and ameba 1.7.0.
private UNFORMATTED   = "formatting './src/blog.cr' produced changes\nformatting './spec/blog_spec.cr' produced changes\n"
private COMPILE_ERROR = %([{"file":"/w/src/blog.cr","line":4,"column":1,"size":1,"message":"instantiating 'f(Int32)'"},) +
                        %({"file":"/w/src/blog.cr","line":2,"column":7,"size":0,"message":"expected argument #1 to 'Int32#+' to be Int32, not String\\n\\nOverloads are:\\n - Int32#+(other : Int32)"}]\n)
private AMEBA = <<-JSON
  {
    "sources": [
      {
        "path": "src/blog.cr",
        "issues": [
          {"rule_name": "Lint/UselessAssign", "severity": "Warning", "message": "Useless assignment to variable `b`",
           "location": {"line": 2, "column": 3}, "end_location": {"line": 2, "column": 3}}
        ]
      },
      {"path": "src/other.cr", "issues": []}
    ],
    "metadata": {"ameba_version": "1.7.0", "crystal_version": "1.22.1"},
    "summary": {"target_sources_count": 2, "issues_count": 1}
  }
  JSON
private AMEBA_CLEAN = %({"sources": [{"path": "src/blog.cr", "issues": []}], "summary": {"issues_count": 0}})
private SPECS_PASS  = "...\n\nFinished in 1.2 milliseconds\n3 examples, 0 failures, 0 errors, 0 pending\n"
private SPECS_FAIL  = "F.\n\nFinished in 1 ms\n2 examples, 1 failures, 0 errors, 0 pending\n\nFailed examples:\n\n" \
                      "crystal spec spec/blog_spec.cr:5 # Blog says hello\n"

private PROJECT = {"src/blog.cr" => "puts 1\n", "spec/blog_spec.cr" => "require \"spec\"\n"}

# A runner that answers each tool from `answers` (keyed by the first argument after the command) and records the calls.
private class FakeTools
  getter calls = [] of Array(String)

  def initialize(@answers : Hash(String, {String, Int32}))
  end

  def runner : Verify::Runner
    Verify::Runner.new do |command, args, _env|
      @calls << [command] + args
      key = command == "crystal" ? (args.first == "run" ? "ameba" : args.first) : "ameba"
      @answers[key]? || {"", 0}
    end
  end

  def tools : Array(String)
    @calls.map { |call| call[0] == "crystal" ? (call[1] == "run" ? "ameba" : call[1]) : "ameba" }
  end
end

private def verify(tools : FakeTools, args = [] of String) : {AzuCLI::Commands::Result, String}
  command = Verify.new
  command.runner = tools.runner
  run_command(command, args)
end

private def document(output : String) : JSON::Any
  JSON.parse(output)
end

describe Verify do
  describe Verify::Report do
    it "names the files the formatter would change" do
      Verify::Report.unformatted(UNFORMATTED).should eq ["src/blog.cr", "spec/blog_spec.cr"]
      Verify::Report.unformatted("").should be_empty
    end

    it "keeps the compiler's diagnostics, the root cause last" do
      diagnostics = Verify::Report.diagnostics("Some warning text\n" + COMPILE_ERROR)
      diagnostics.size.should eq 2
      diagnostics.last["line"].should eq 2
      diagnostics.last["message"].as_s.should start_with "expected argument #1"
      Verify::Report.diagnostics("Error: not json\n").should be_empty
    end

    it "names files relative to the project, as the other steps do" do
      diagnostics = Verify::Report.diagnostics(COMPILE_ERROR, "/w")
      diagnostics.map(&.["file"].as_s).should eq ["src/blog.cr", "src/blog.cr"]
      Verify::Report.diagnostics(COMPILE_ERROR, "/elsewhere").first["file"].should eq "/w/src/blog.cr"
    end

    it "flattens ameba's issues into file, line, column, rule and message" do
      issues = Verify::Report.issues("Compiling...\n" + AMEBA)
      issues.size.should eq 1
      issue = issues.first
      issue["file"].should eq "src/blog.cr"
      issue["line"].should eq 2
      issue["column"].should eq 3
      issue["rule"].should eq "Lint/UselessAssign"
      issue["message"].as_s.should contain "`b`"
      Verify::Report.issues("no json here").should be_empty
    end
  end

  it "runs format, compile, lint and specs in order and answers one document" do
    in_tmp_project(files: PROJECT.merge({"lib/ameba/bin/ameba.cr" => ""})) do
      tools = FakeTools.new({"spec" => {SPECS_PASS, 0}, "ameba" => {AMEBA_CLEAN, 0}})
      result, output = verify(tools, ["--json"])

      result.exit_code.should eq 0
      tools.tools.should eq %w[tool build ameba spec]
      answer = document(output)
      answer["v"].should eq 1
      answer["ok"].should eq true
      answer["failed_step"].raw.should be_nil
      answer["steps"].as_a.map(&.["name"].as_s).should eq Verify::STEPS
      answer["steps"].as_a.all?(&.["ok"].as_bool).should be_true
      answer["steps"][1]["main"].should eq "src/blog.cr"
      answer["steps"][3]["examples"].should eq 3
      tools.calls[1].should eq ["crystal", "build", "--no-codegen", "-f", "json", "src/blog.cr"]
    end
  end

  it "stops at the first failure and says what it was" do
    in_tmp_project(files: PROJECT) do
      tools = FakeTools.new({"build" => {COMPILE_ERROR, 1}})
      result, output = verify(tools, ["--json"])

      result.exit_code.should eq 1
      tools.tools.should eq %w[tool build]
      answer = document(output)
      answer["ok"].should eq false
      answer["failed_step"].should eq "compile"
      compile = answer["steps"][1]
      compile["ok"].should eq false
      compile["diagnostics"].as_a.size.should eq 2
      compile["error"]["line"].should eq 2
      answer["steps"][2]["skipped"].should eq "earlier failure"
      answer["steps"][3]["skipped"].should eq "earlier failure"
    end
  end

  it "reports the unformatted files, the lint issues and the failing examples" do
    in_tmp_project(files: PROJECT) do
      _result, output = verify(FakeTools.new({"tool" => {UNFORMATTED, 1}}), ["--json"])
      document(output)["steps"][0]["files"].should eq JSON.parse(%(["src/blog.cr", "spec/blog_spec.cr"]))
    end
    in_tmp_project(files: PROJECT.merge({"bin/ameba" => ""})) do
      tools = FakeTools.new({"ameba" => {AMEBA, 1}})
      _result, output = verify(tools, ["--json"])
      tools.calls.last.first(2).should eq ["bin/ameba", "--format"]
      lint = document(output)["steps"][2]
      lint["ok"].should eq false
      lint["issues"][0]["rule"].should eq "Lint/UselessAssign"
    end
    in_tmp_project(files: PROJECT) do
      _result, output = verify(FakeTools.new({"spec" => {SPECS_FAIL, 1}}), ["--json"])
      specs = document(output)["steps"][3]
      specs["failures"].should eq 1
      specs["failed"][0]["file"].should eq "spec/blog_spec.cr"
    end
  end

  it "skips lint when ameba is not installed, and the steps it is told to skip" do
    in_tmp_project(files: PROJECT) do
      tools = FakeTools.new({"spec" => {SPECS_PASS, 0}})
      result, output = verify(tools, ["--json", "--skip", "specs", "--skip=format"])

      result.exit_code.should eq 0
      tools.tools.should eq %w[build]
      steps = document(output)["steps"]
      steps[0]["skipped"].should eq "--skip"
      steps[2]["skipped"].should eq "ameba is not installed"
      steps[3]["skipped"].should eq "--skip"
    end
  end

  it "refuses a step it does not know, with exit code 2" do
    in_tmp_project(files: PROJECT) do
      tools = FakeTools.new({} of String => {String, Int32})
      result, _output = verify(tools, ["--skip", "lnt"])

      result.exit_code.should eq 2
      result.error.should contain "lnt"
      tools.calls.should be_empty
    end
  end

  it "prints one line per step without --json" do
    in_tmp_project(files: PROJECT) do
      result, output = verify(FakeTools.new({"build" => {COMPILE_ERROR, 1}}))

      result.exit_code.should eq 1
      lines = output.lines
      lines[0].should start_with "ok      format"
      lines[1].should start_with "FAILED  compile: /w/src/blog.cr:2:7 expected argument #1"
      lines[2].should eq "skipped lint: earlier failure"
    end
  end
end
