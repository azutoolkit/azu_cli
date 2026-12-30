require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Mail = AzuCLI::Mail

private PROJECT = {"src/blog.cr" => "puts 1\n", Mail::MODULE => ""}
private WELCOME = {name: "UserMailer#welcome", headers: [{name: "Subject", value: "Welcome"}], html: "<h1>Welcome</h1>", text: "Welcome, Ada",
                   problem: nil, attachments: [{filename: "terms.pdf", content_type: "application/pdf", bytes: 12}]}

private def run(answer, args : Array(String), code = 0) : {AzuCLI::Commands::Result, String, Array(String?)}
  asked = [] of String?
  command = AzuCLI::Commands::MailPreview.new
  command.runner = Mail::Runner.new do |_command, _args, env|
    env = env.not_nil!
    asked << env[Mail::NAME]
    File.write(env[Mail::OUTPUT].to_s, answer.to_json) if code.zero?
    {"undefined constant Foo\n", code}
  end
  result, output = run_command(command, args)
  {result, output, asked}
end

describe AzuCLI::Commands::MailPreview do
  it "lists the previews as lines, and as one document with --json" do
    in_tmp_project(files: PROJECT) do
      result, output, asked = run({ok: true, previews: ["UserMailer#welcome"]}, [] of String)
      result.exit_code.should eq 0
      output.should eq "UserMailer#welcome\n"
      asked.should eq [nil]
      _, output, _ = run({ok: true, previews: ["UserMailer#welcome"]}, ["--json"])
      JSON.parse(output).should eq JSON.parse(%({"v": 1, "previews": ["UserMailer#welcome"]}))
    end
  end

  it "shows a preview's headers, attachments and text" do
    in_tmp_project(files: PROJECT) do
      result, output, asked = run({ok: true, preview: WELCOME}, ["UserMailer#welcome"])
      result.exit_code.should eq 0
      asked.should eq ["UserMailer#welcome"]
      output.should eq "Subject: Welcome\nAttachment: terms.pdf (application/pdf, 12 bytes)\n\nWelcome, Ada\n"
    end
  end

  it "writes one body to a file" do
    in_tmp_project(files: PROJECT) do
      result, output, _ = run({ok: true, preview: WELCOME}, ["UserMailer#welcome", "--part", "html", "--output", "welcome.html"])
      result.exit_code.should eq 0
      File.read("welcome.html").should eq "<h1>Welcome</h1>"
      output.should_not contain "<h1>"
      result, _, _ = run({ok: true, preview: WELCOME}, ["UserMailer#welcome", "--output", "missing/welcome.html"])
      result.exit_code.should eq 1
      result, _, _ = run({ok: true, preview: WELCOME.merge(html: nil)}, ["UserMailer#welcome", "--part", "html"])
      result.exit_code.should eq 1
      result.error.to_s.should contain "no html body"
    end
  end

  it "passes on why there is no preview, and what the compiler said" do
    in_tmp_project(files: PROJECT) do
      result, _, _ = run({ok: false, error: "There is no preview X#y", previews: ["UserMailer#welcome"]}, ["X#y"])
      result.exit_code.should eq 1
      result.error.to_s.should contain "There is no preview X#y. Previews: UserMailer#welcome"
      result, _, _ = run(nil, [] of String, code: 1)
      result.exit_code.should eq 1
      result.error.to_s.should contain "undefined constant Foo"
      Dir.glob("tmp_mail_*").should be_empty
    end
  end

  it "refuses a wrong call before it compiles, and an azu without previews" do
    in_tmp_project(files: PROJECT) do
      [["a", "b"], ["--output", "x.html"], ["--part", "html"], ["UserMailer#welcome", "--part", "rtf"]].each do |args|
        result, _, asked = run({ok: true}, args)
        result.exit_code.should eq 2
        asked.should be_empty
      end
    end
    in_tmp_project(files: {"src/blog.cr" => ""}) do
      result, _, asked = run({ok: true}, [] of String)
      result.exit_code.should eq 1
      result.error.to_s.should contain "shards update azu"
      asked.should be_empty
    end
  end
end
