require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Mailbox = AzuCLI::Mailbox

private PROJECT = {
  Mailbox::MODULE               => "",
  Mailbox::REPORTS              => "class_property inbound_mail_kept",
  "src/blog.cr"                 => "puts 1\n",
  "src/initializers/mailbox.cr" => %(require "azu/mailbox/ingress"\n),
  "mail.eml"                    => "Subject: Hello\r\n\r\nHi\r\n",
}

# Runs *command* with an app that gives *answers*, one for each time it is asked.
private def ask(command, answers : Array, args = [] of String, code = 0) : {AzuCLI::Commands::Result, String, Array(JSON::Any)}
  asked = [] of JSON::Any
  command.runner = Mailbox::Runner.new do |_command, _args, env|
    env = env.not_nil!
    asked << JSON.parse(env[Mailbox::REQUEST].to_s)
    File.write(env[Mailbox::OUTPUT].to_s, answers[asked.size - 1].to_json) if code.zero?
    {"undefined constant Foo\n", code}
  end
  result, output = run_command(command, args)
  {result, output, asked}
end

private ROUTES = {ok: true, routes: [{takes: "an address", mailbox: "Blog::SupportMailbox"}, {takes: "every mail", mailbox: "Blog::OtherMailbox"}], queued: true}
private LIST   = {ok: true, mails: {counts: {pending: 1, processing: 0, delivered: 2, failed: 0, bounced: 0}, late: 1, recent: [
  {id: 3, at: "2026-01-01T10:00:00Z", provider: "relay", status: "delivered", mailbox: "Blog::SupportMailbox", bytes: 2048},
  {id: 2, at: "2026-01-01T09:00:00Z", provider: "postmark", status: "pending", mailbox: nil, bytes: 10},
]}}

private def delivered(status = "delivered", *, mailbox = "Blog::SupportMailbox", processed = true, duplicate = false, error = nil)
  {ok: true, mail: {id: 7, status: status, mailbox: mailbox, processed: processed, duplicate: duplicate, error: error}}
end

describe AzuCLI::Commands::MailboxRoutes do
  it "lists the routes in order, without an address, and says when nothing processes mails" do
    in_tmp_project(files: PROJECT) do
      result, output, asked = ask(AzuCLI::Commands::MailboxRoutes.new, [ROUTES])
      result.exit_code.should eq 0
      asked.should eq [JSON.parse(%({"action": "routes"}))]
      output.should eq "1  an address  Blog::SupportMailbox\n2  every mail  Blog::OtherMailbox\n"
      _, output, _ = ask(AzuCLI::Commands::MailboxRoutes.new, [ROUTES.merge({queued: false})])
      output.should contain "azu generate joobq"
      _, output, _ = ask(AzuCLI::Commands::MailboxRoutes.new, [{ok: true, routes: [] of String, queued: true}])
      output.should contain "azu generate mailbox"
      _, output, _ = ask(AzuCLI::Commands::MailboxRoutes.new, [ROUTES], ["--json"])
      JSON.parse(output).should eq JSON.parse({v: 1, routes: ROUTES[:routes], queued: true}.to_json)
    end
  end
end

describe AzuCLI::Commands::MailboxList do
  it "counts the mails and lists the newest" do
    in_tmp_project(files: PROJECT) do
      result, output, _ = ask(AzuCLI::Commands::MailboxList.new, [LIST])
      result.exit_code.should eq 0
      output.should contain "1 pending, 2 delivered\n"
      output.should contain "1 waits for more than 5 minutes"
      output.should match(/^3  2026-01-01 10:00:00  relay +delivered  2\.0KiB +Blog::SupportMailbox$/m)
      output.should match(/^2  2026-01-01 09:00:00  postmark +pending +10B +-$/m)
      _, output, _ = ask(AzuCLI::Commands::MailboxList.new, [LIST], ["--json"])
      JSON.parse(output).should eq JSON.parse({v: 1, mails: LIST[:mails]}.to_json)
      _, output, _ = ask(AzuCLI::Commands::MailboxList.new, [{ok: true, mails: {counts: {pending: 0}, late: 0, recent: [] of String}}])
      output.should eq "No mail came yet\n"
    end
  end
end

describe AzuCLI::Commands::MailboxDeliver do
  it "gives the file to the app and says what became of it" do
    in_tmp_project(files: PROJECT) do
      result, output, asked = ask(AzuCLI::Commands::MailboxDeliver.new, [delivered], ["mail.eml", "--to", "Support@example.com"])
      result.exit_code.should eq 0
      output.should eq "Mail 7: delivered, by Blog::SupportMailbox\n"
      asked.should eq [JSON.parse({action: "deliver", path: File.expand_path("mail.eml"), to: "Support@example.com", yes: false}.to_json)]
      _, output, _ = ask(AzuCLI::Commands::MailboxDeliver.new, [delivered], ["mail.eml", "--json"])
      JSON.parse(output).should eq JSON.parse({v: 1, mail: delivered[:mail]}.to_json)
    end
  end

  it "exits 1 when the mailbox failed, no route takes the mail, or it was processed before" do
    in_tmp_project(files: PROJECT) do
      {
        {delivered("failed", error: "KeyError: Missing hash key"), "KeyError"},
        {delivered("failed", mailbox: nil), "no route takes"},
        {delivered("delivered", processed: false, duplicate: true), "came before"},
        {delivered("processing", processed: false, duplicate: true), "being processed"},
      }.each do |answer, message|
        result, _, _ = ask(AzuCLI::Commands::MailboxDeliver.new, [answer], ["mail.eml"])
        result.exit_code.should eq 1
        result.error.to_s.should contain message
      end
      ask(AzuCLI::Commands::MailboxDeliver.new, [delivered("bounced")], ["mail.eml"])[0].exit_code.should eq 0
      ask(AzuCLI::Commands::MailboxDeliver.new, [delivered(duplicate: true)], ["mail.eml"])[0].exit_code.should eq 0
    end
  end

  it "needs --yes without a terminal when the app would really send mail, or runs in production" do
    in_tmp_project(files: PROJECT) do
      result, _, asked = ask(AzuCLI::Commands::MailboxDeliver.new, [{ok: true, confirm: "the app really sends mail (smtp)"}], ["mail.eml"])
      result.exit_code.should eq 2
      result.error.to_s.should contain "really sends mail"
      asked.size.should eq 1
      _, _, asked = ask(AzuCLI::Commands::MailboxDeliver.new, [delivered], ["mail.eml", "--yes"])
      asked.first["yes"].as_bool.should be_true
    end
  end

  it "refuses a call without one readable file, before it compiles" do
    in_tmp_project(files: PROJECT) do
      [[] of String, ["a.eml", "b.eml"], ["missing.eml"], ["src"], ["mail.eml", "--to", " "]].each do |args|
        result, _, asked = ask(AzuCLI::Commands::MailboxDeliver.new, [delivered], args)
        result.exit_code.should eq 2
        asked.should be_empty
      end
    end
  end
end

describe AzuCLI::Commands::MailboxIncinerate do
  it "deletes only with --yes when there is no terminal, and --dry-run only counts" do
    in_tmp_project(files: PROJECT) do
      result, _, asked = ask(AzuCLI::Commands::MailboxIncinerate.new, [{ok: true, mails: 2}])
      result.exit_code.should eq 2
      asked.should be_empty
      result, output, asked = ask(AzuCLI::Commands::MailboxIncinerate.new, [{ok: true, mails: 2}], ["--dry-run"])
      result.exit_code.should eq 0
      output.should eq "Would delete 2 mails\n"
      asked.first.should eq JSON.parse(%({"action": "incinerate", "older_than_days": null, "dry_run": true}))
      _, output, asked = ask(AzuCLI::Commands::MailboxIncinerate.new, [{ok: true, mails: 1}], ["--yes", "--older-than", "7"])
      output.should eq "Deleted 1 mail\n"
      asked.first.should eq JSON.parse(%({"action": "incinerate", "older_than_days": 7, "dry_run": false}))
      _, output, _ = ask(AzuCLI::Commands::MailboxIncinerate.new, [{ok: true, mails: 1}], ["--yes", "--json"])
      JSON.parse(output).should eq JSON.parse(%({"v": 1, "dry_run": false, "mails": 1}))
      %w[0 -5 x 1.5 99999].each do |days|
        ask(AzuCLI::Commands::MailboxIncinerate.new, [{ok: true, mails: 1}], ["--yes", "--older-than=#{days}"])[0].exit_code.should eq 2
      end
    end
  end
end

describe "the commands that ask the app about its mailbox" do
  it "refuse before they compile: a wrong call, an older azu, an app without mailbox" do
    {AzuCLI::Commands::MailboxRoutes, AzuCLI::Commands::MailboxList, AzuCLI::Commands::MailboxIncinerate}.each do |command|
      {
        {PROJECT, ["x"], 2, "no arguments"},
        {PROJECT.reject(Mailbox::MODULE), [] of String, 1, "shards update azu"},
        {PROJECT.merge({Mailbox::REPORTS => ""}), [] of String, 1, "azu 1.39.1"},
        {PROJECT.reject("src/initializers/mailbox.cr"), [] of String, 1, "azu mailbox:install"},
      }.each do |files, args, code, message|
        in_tmp_project(files: files) do
          result, _, asked = ask(command.new, [ROUTES], args)
          result.exit_code.should eq code
          result.error.to_s.should contain message
          asked.should be_empty
        end
      end
    end
  end

  it "pass on what the app or the compiler said, and leave no file" do
    in_tmp_project(files: PROJECT) do
      result, _, _ = ask(AzuCLI::Commands::MailboxList.new, [{ok: false, error: "no such table: azu_inbound_emails"}])
      result.exit_code.should eq 1
      result.error.to_s.should contain "azu db:migrate"
      result, _, _ = ask(AzuCLI::Commands::MailboxList.new, [LIST], code: 1)
      result.error.to_s.should contain "undefined constant Foo"
      Dir.glob("*mailbox_*").should be_empty
    end
  end
end
