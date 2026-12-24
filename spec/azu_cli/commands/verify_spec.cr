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
  getter environments = {} of String => Hash(String, String?)?

  def initialize(@answers : Hash(String, {String, Int32}))
  end

  def runner : Verify::Runner
    Verify::Runner.new do |command, args, env|
      @calls << [command] + args
      key = tool(command, args)
      @environments[key] = env
      @answers[key]? || {"", 0}
    end
  end

  def tools : Array(String)
    @calls.map { |call| tool(call[0], call[1..]) }
  end

  # `crystal run` is ameba, or the contracts or models script (a scratch file named tmp_contracts_* or tmp_verify_*).
  private def tool(command : String, args : Array(String)) : String
    return "ameba" unless command == "crystal"
    return args.first unless args.first == "run"
    script = args[1]? || ""
    return "contracts" if script.includes?("tmp_contracts_")
    return "models" if script.includes?("tmp_verify_")
    "ameba"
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

  it "runs format, compile, contracts, models, verified, lint and specs in order and answers one document" do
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
      answer["steps"][6]["examples"].should eq 3
      tools.calls[1].should eq ["crystal", "build", "--no-codegen", "-f", "json", "src/blog.cr"]
    end
  end

  it "runs the specs without the development settings it read from .env files" do
    in_tmp_project(files: PROJECT) do
      AzuCLI::DotEnv.applied.clear
      AzuCLI::DotEnv.applied << "DATABASE_URL"
      tools = FakeTools.new({"spec" => {SPECS_PASS, 0}, "ameba" => {AMEBA_CLEAN, 0}})
      verify(tools, ["--json"])
      tools.environments["spec"].should eq({"DATABASE_URL" => nil, "CRYSTAL_ENV" => "test"})
    ensure
      AzuCLI::DotEnv.applied.clear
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
      answer["steps"].as_a[3..].all?(&.["skipped"].==("earlier failure")).should be_true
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
      lint = document(output)["steps"][5]
      lint["ok"].should eq false
      lint["issues"][0]["rule"].should eq "Lint/UselessAssign"
    end
    in_tmp_project(files: PROJECT) do
      _result, output = verify(FakeTools.new({"spec" => {SPECS_FAIL, 1}}), ["--json"])
      specs = document(output)["steps"][6]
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
      steps[2]["skipped"].as_s.should contain "azu 1.11.0"
      steps[3]["skipped"].as_s.should contain "azu 1.14.0"
      steps[4]["skipped"].should eq "no type is marked @[Azu::Verified]"
      steps[5]["skipped"].should eq "ameba is not installed"
      steps[6]["skipped"].should eq "--skip"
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
      lines[2].should eq "skipped contracts: earlier failure"
      lines[3].should eq "skipped models: earlier failure"
      lines[4].should eq "skipped verified: earlier failure"
      lines[5].should eq "skipped lint: earlier failure"
    end
  end
  describe "the contracts step" do
    contracts_project = PROJECT.merge({"shard.yml" => "name: blog\n", AzuCLI::Contracts::MODULE => ""})
    rule = %({"symbol":"Blog::SignUp.name","kind":"validate","text":"{size: 2..50}","sha256":"a1"})
    looser = %({"symbol":"Blog::SignUp.name","kind":"validate","text":"{size: 1..500}","sha256":"b2"})
    report = ->(entries : String) { {"Compiling...\n#{AzuCLI::Contracts::MARKER}[#{entries}]\n", 0} }

    it "is skipped until there is a lockfile, and passes when nothing changed" do
      in_tmp_project(files: contracts_project) do
        _result, output = verify(FakeTools.new({"contracts" => report.call(rule)}), ["--json", "--skip", "specs"])
        document(output)["steps"][2]["skipped"].as_s.should contain "azu contracts:accept"
      end
      in_tmp_project(files: contracts_project.merge({AzuCLI::Contracts::FILE => %({"v": 1, "entries": [\n  #{rule}\n]}\n)})) do
        tools = FakeTools.new({"contracts" => report.call(rule)})
        result, output = verify(tools, ["--json", "--skip", "specs"])
        result.exit_code.should eq 0
        tools.tools.should contain "contracts"
        document(output)["steps"][2]["entries"].should eq 1
      end
    end

    it "fails with spec_mutation and the before and after of each changed promise" do
      in_tmp_project(files: contracts_project.merge({AzuCLI::Contracts::FILE => %({"v": 1, "entries": [\n  #{rule}\n]}\n)})) do
        tools = FakeTools.new({"contracts" => report.call(looser)})
        result, output = verify(tools, ["--json"])

        result.exit_code.should eq 1
        answer = document(output)
        answer["failed_step"].should eq "contracts"
        step = answer["steps"][2]
        step["error"].should eq "spec_mutation"
        change = step["changes"][0]
        change["symbol"].should eq "Blog::SignUp.name"
        change["change"].should eq "changed"
        change["before"].should eq "{size: 2..50}"
        change["after"].should eq "{size: 1..500}"
        tools.tools.should_not contain "spec"

        _result, plain = verify(FakeTools.new({"contracts" => report.call(looser)}))
        plain.should contain "FAILED  contracts: 1 promise(s) changed (spec_mutation)"
        plain.should contain "  - {size: 2..50}"
        plain.should contain "  + {size: 1..500}"
      end
    end

    it "fails when the app cannot be loaded to list its contracts" do
      in_tmp_project(files: contracts_project) do
        result, output = verify(FakeTools.new({"contracts" => {"Error: undefined constant Blogg", 1}}), ["--json"])
        result.exit_code.should eq 1
        document(output)["steps"][2]["error"].as_s.should contain "could not be loaded"
      end
    end
  end

  describe "the models step" do
    models_project = PROJECT.merge({"shard.yml" => "name: blog\n", AzuCLI::Models::MODULE => ""})
    warning = %({"check":"access.agent_writes","subject":"POST /posts","message":"open to agents","severity":"warning","handler":"Blog::Posts::CreateEndpoint"})
    error = %({"check":"runs.waits","subject":"publish/ship","message":"approval :ship waits for a decision with no timeout","severity":"error"})
    exempt = %({"check":"access.admin_mfa","subject":"GET /admin","message":"needs admin","severity":"error","exempt":"behind the VPN"})
    report = ->(findings : String) { {"Compiling...\nINFO - booted\n#{AzuCLI::Models::MARKER}{\"v\":1,\"ok\":true,\"findings\":[#{findings}]}\n", 0} }

    it "passes with warnings and exempt errors, and lists them" do
      in_tmp_project(files: models_project) do
        tools = FakeTools.new({"models" => report.call("#{warning},#{exempt}")})
        result, output = verify(tools, ["--json", "--skip", "specs"])
        result.exit_code.should eq 0
        tools.tools.should contain "models"
        step = document(output)["steps"][3]
        step["ok"].should eq true
        step["errors"].should eq 0
        step["warnings"].should eq 1
        step["findings"].as_a.map(&.["check"].as_s).should eq ["access.agent_writes", "access.admin_mfa"]
        step["findings"][1]["exempt"].should eq "behind the VPN"
      end
    end

    it "fails on an error nothing exempts, and names it" do
      in_tmp_project(files: models_project) do
        tools = FakeTools.new({"models" => report.call("#{warning},#{error}")})
        result, output = verify(tools, ["--json"])
        result.exit_code.should eq 1
        answer = document(output)
        answer["failed_step"].should eq "models"
        answer["steps"][3]["errors"].should eq 1
        tools.tools.should_not contain "spec"

        _result, plain = verify(FakeTools.new({"models" => report.call("#{warning},#{error}")}))
        lines = plain.lines
        lines.should contain "FAILED  models: 1 error(s), 1 warning(s)"
        index = lines.index!("FAILED  models: 1 error(s), 1 warning(s)")
        lines[index + 1].should start_with "error   runs.waits publish/ship"
        lines[index + 2].should start_with "warning access.agent_writes POST /posts"
      end
    end

    it "fails when the app cannot be loaded to check it" do
      in_tmp_project(files: models_project) do
        result, output = verify(FakeTools.new({"models" => {"Error: undefined constant Blogg", 1}}), ["--json"])
        result.exit_code.should eq 1
        document(output)["steps"][3]["error"].as_s.should contain "could not be loaded"
      end
    end

    it "loads the app and azu/verify in its script, and reads the marker after the app's own logs" do
      script = AzuCLI::Models.script("./src/blog.cr")
      script.should contain %(require "./src/blog.cr")
      script.should contain %(require "azu/verify")
      AzuCLI::Models.parse(report.call(warning)[0]).first.subject.should eq "POST /posts"
      expect_raises(AzuCLI::Models::Error) { AzuCLI::Models.parse("nothing here") }
    end
  end

  describe "the verified step" do
    marked = <<-CRYSTAL
      module Blog
        @[Azu::Verified]
        struct Transfer
          def call(id : Int64?, db)
            id.not_nil!
            amount = db.scalar("SELECT amount FROM t WHERE id = \#{id}").as(Int64)
            buffer = uninitialized UInt8[4]
            sleep 1.second
            system("ls")
            Process.run("ls")
            `ls`
            db.exec("UPDATE t SET x = $1", amount)
            id.as?(Int64)
          rescue
          end

          def other
          rescue Exception
          rescue ArgumentError
          end
        end

        struct Free
          def call(id : Int64?)
            id.not_nil!
          end
        end
      end
      CRYSTAL

    it "finds each rule in a marked type, and nothing in an unmarked one" do
      issues, types = AzuCLI::Verified.check_source(marked, "src/blog/transfer.cr")
      types.should eq 1
      issues.map(&.rule).should eq %w[not_nil cast sql_text uninitialized sleep process process process rescue_all rescue_all]
      issues.all?(&.type.==("Transfer")).should be_true
      issues.first.line.should eq 5
      issues.first.file.should eq "src/blog/transfer.cr"
    end

    it "reads ::Azu::Verified and a plain Verified, and leaves a file that does not parse to the compile step" do
      AzuCLI::Verified.check_source("@[::Azu::Verified]\nclass A\n  def a(x)\n    x.not_nil!\n  end\nend\n", "a.cr")[0].size.should eq 1
      AzuCLI::Verified.check_source("@[Verified]\n@[Other]\nclass A\n  def a(x)\n    x.as(Int32)\n  end\nend\n", "a.cr")[0].size.should eq 1
      AzuCLI::Verified.check_source("class A\n  def a(\n", "a.cr").should eq({[] of AzuCLI::Verified::Issue, 0})
    end

    it "fails the run on an issue and passes a clean marked type" do
      in_tmp_project(files: PROJECT.merge({"src/blog/transfer.cr" => marked})) do
        result, output = verify(FakeTools.new({} of String => {String, Int32}), ["--json", "--skip", "specs"])
        result.exit_code.should eq 1
        answer = document(output)
        answer["failed_step"].should eq "verified"
        step = answer["steps"][4]
        step["types"].should eq 1
        step["issues"][0]["rule"].should eq "not_nil"
        step["issues"][0]["file"].should eq "src/blog/transfer.cr"
      end
      clean = "@[Azu::Verified]\nstruct Clean\n  def call(x : Int32?) : Int32\n    x || 0\n  end\nend\n"
      in_tmp_project(files: PROJECT.merge({"src/clean.cr" => clean})) do
        result, output = verify(FakeTools.new({} of String => {String, Int32}), ["--json", "--skip", "specs"])
        result.exit_code.should eq 0
        document(output)["steps"][4]["types"].should eq 1
      end
    end
  end
end
