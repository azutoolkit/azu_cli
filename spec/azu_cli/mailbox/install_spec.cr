require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Mailbox = AzuCLI::Mailbox

private AZU = {Mailbox::MODULE => ""}
private WEB = AZU.merge({
  "shard.yml"        => "name: blog\ndependencies:\n  azu:\n    github: azutoolkit/azu\n",
  "src/blog.cr"      => "require \"./initializers/**\"\nrequire \"./mailers/**\"\nrequire \"./middleware/**\"\nrequire \"./endpoints/**\"\n",
  "src/db/schema.cr" => "BlogDB = Azu::CQL.schema :blog_db do\nend\n",
  ".env"             => "PORT=4000\n",
  ".env.example"     => "PORT=4000\n",
})
private JOBS = WEB.merge({
  "shard.yml"                 => "name: blog\ndependencies:\n  azu:\n    github: azutoolkit/azu\n  joobq:\n    github: azutoolkit/joobq\n",
  "src/initializers/joobq.cr" => "require \"joobq\"\n",
  "src/worker.cr"             => "require \"./blog\"\n\n# Starts the queues and blocks\nJoobQ.forge\n",
})

private def install(args = [] of String)
  run_command(AzuCLI::Commands::MailboxInstall.new, args)
end

private def generate(*args : String)
  run_command(AzuCLI::Commands::Generate.new, ["mailbox"] + args.to_a)
end

private def project_files
  Dir.glob("**/*", match: :all).select { |path| File.file?(path) }.to_h { |path| {path, File.read(path)} }
end

describe AzuCLI::Commands::MailboxInstall do
  it "writes the tables, the initializer, the routes and the settings, and prints no secret" do
    in_tmp_project(files: WEB) do
      result, output = install
      result.exit_code.should eq 0
      initializer = File.read("src/initializers/mailbox.cr")
      initializer.should contain "Azu::Mailbox.bind(BlogDB)"
      initializer.should contain %(mount Azu::Mailbox.app, at: "/inbound")
      migration = Dir.glob("src/db/migrations/*_create_azu_mailbox.cr").first
      File.read(migration).should contain "CQL::Migration(#{File.basename(migration).split('_').first}_i64)"
      File.read("src/mailboxes/routes.cr").should contain "Azu::Mailbox.routing do"
      File.read("src/blog.cr").should contain %(require "./mailboxes/**"\nrequire "./middleware/**")
      secret = File.read(".env").match!(/^MAILBOX_RELAY_PASSWORD=([0-9a-f]{64})$/m)[1]
      output.should_not contain secret
      example = File.read(".env.example")
      example.should contain "\nMAILBOX_RELAY_PASSWORD=\n"
      example.should contain "\nMAILBOX_SES_TOPIC=\n"
      example.should_not contain secret
    end
  end

  # azu/mailbox loads azu/mail (a bounce can be answered), whose boot check wants a real transport in production.
  it "says that production needs MAIL_URL, unless the app sends mail already" do
    in_tmp_project(files: WEB) do
      install[1].should contain "MAIL_URL"
      File.read(".env.example").should contain "\nMAIL_URL=\n"
    end
    in_tmp_project(files: WEB.merge({"src/initializers/mail.cr" => "require \"azu/mail\"\n", ".env.example" => "PORT=4000\n# MAIL_URL=\n"})) do
      install[1].should_not contain "MAIL_URL"
      File.read(".env.example").scan("MAIL_URL").size.should eq 1
    end
  end

  it "says that nothing processes mails without JoobQ, and wires the queue and the worker with it" do
    in_tmp_project(files: WEB) do
      _, output = install
      output.should contain "azu generate joobq"
      File.read("src/initializers/mailbox.cr").should_not match(/^require "azu\/mailbox\/joobq"/m)
    end
    in_tmp_project(files: JOBS) do
      result, output = install
      result.exit_code.should eq 0
      output.should_not contain "azu generate joobq"
      initializer = File.read("src/initializers/mailbox.cr")
      initializer.should contain %(require "azu/mailbox/joobq")
      initializer.should contain %(job_class_name: "Azu::Mailbox::RoutingJob")
      # A schedule starts where it is declared, and every process loads the initializers
      initializer.should_not contain "SweepJob"
      worker = File.read("src/worker.cr")
      worker.should contain "every 5.minutes, Azu::Mailbox::SweepJob"
      worker.index!("SweepJob").should be < worker.index!("JoobQ.forge")
    end
  end

  it "adds the jobs with --force once the app has JoobQ, and keeps the routes" do
    in_tmp_project(files: WEB) do
      install
      File.write("src/mailboxes/routes.cr", "# mine\n")
      before = project_files
      install[0].exit_code.should eq 1
      project_files.should eq before
      JOBS.each { |path, content| Dir.mkdir_p(File.dirname(path)); File.write(path, content) unless path.starts_with?(".env") }
      2.times { install(["--force"])[0].exit_code.should eq 0 }
      File.read("src/initializers/mailbox.cr").should contain "azu/mailbox/joobq"
      File.read("src/mailboxes/routes.cr").should eq "# mine\n"
      File.read("src/worker.cr").scan("SweepJob").size.should eq 1
      Dir.glob("src/db/migrations/*").size.should eq 1
      File.read(".env").should eq before[".env"]
    end
  end

  it "warns about mails over 64 KB on MySQL" do
    in_tmp_project(files: WEB.merge({"shard.yml" => WEB["shard.yml"] + "  mysql:\n    github: crystal-lang/crystal-mysql\n"})) do
      install[1].should contain "azu/mailbox/storage"
    end
  end

  it "refuses a project without a database, an azu that cannot route, and arguments, and writes nothing" do
    {
      {WEB.reject("src/db/schema.cr"), [] of String, 1, "src/db/schema.cr"},
      {WEB.reject(Mailbox::MODULE), [] of String, 1, "shards update azu"},
      {WEB, ["x"], 2, "no arguments"},
    }.each do |files, args, code, message|
      in_tmp_project(files: files) do
        before = project_files
        result, _ = install(args)
        result.exit_code.should eq code
        result.error.to_s.should contain message
        project_files.should eq before
      end
    end
  end
end

describe "azu generate mailbox" do
  it "writes the mailbox and its spec, and a route for each address" do
    in_tmp_project(files: WEB) do
      install
      result, _ = generate("Support", "support@example.com", "Help@Example.com")
      result.exit_code.should eq 0
      File.read("src/mailboxes/support_mailbox.cr").should contain "class SupportMailbox < Azu::Mailbox::Base"
      File.read("spec/mailboxes/support_mailbox_spec.cr").should contain %q[inbound_mail(to: "support@example.com"]
      File.exists?("spec/support/inbound_mail.cr").should be_true
      routes = File.read("src/mailboxes/routes.cr")
      routes.should contain %(  route "support@example.com", to: Blog::SupportMailbox\n  route "help@example.com", to: Blog::SupportMailbox\n)
    end
  end

  it "puts a new route above the one for every mail, which would take it" do
    in_tmp_project(files: WEB) do
      install
      source = File.read("src/mailboxes/routes.cr").sub(/^end$/m, "  route :all, to: Blog::OtherMailbox\nend")
      File.write("src/mailboxes/routes.cr", source)
      generate("SupportMailbox", "support@example.com")
      routes = File.read("src/mailboxes/routes.cr")
      routes.index!("to: Blog::SupportMailbox").should be < routes.index!("route :all, to: Blog::OtherMailbox")
    end
  end

  it "uses an address of its own without one, and says to change it" do
    in_tmp_project(files: WEB) do
      install
      result, output = generate("OrderReply")
      result.exit_code.should eq 0
      File.read("src/mailboxes/routes.cr").should contain %(route "order-reply@example.com", to: Blog::OrderReplyMailbox)
    end
  end

  it "says what to add when the routes are not where it put them" do
    in_tmp_project(files: WEB) do
      install
      File.write("src/mailboxes/routes.cr", "# mine\n")
      generate("Support", "support@example.com")[0].exit_code.should eq 0
      File.read("src/mailboxes/routes.cr").should eq "# mine\n"
    end
  end

  it "refuses what would not work, and writes nothing" do
    {
      {["Support", "not-an-address"], 2, "not an address"},
      {["Support", "a\#{exit}@example.com"], 2, "not an address"},
      {["Support", "taken@example.com"], 2, "goes to Blog::OtherMailbox"},
      {["Support", "a@example.com", "A@example.com"], 2, "twice"},
      {["Sup-port", "a@example.com"], 2, "Invalid mailbox name"},
      {["Mailbox"], 2, "Name the mailbox"},
    }.each do |args, code, message|
      in_tmp_project(files: WEB) do
        install
        File.write("src/mailboxes/routes.cr", "Azu::Mailbox.routing do\n  route \"Taken@example.com\", to: Blog::OtherMailbox\nend\n")
        before = project_files
        result, _ = run_command(AzuCLI::Commands::Generate.new, ["mailbox"] + args)
        result.exit_code.should eq code
        result.error.to_s.should contain message
        project_files.should eq before
      end
    end
    in_tmp_project(files: WEB) do
      generate("Support")[0].error.to_s.should contain "azu mailbox:install"
    end
    in_tmp_project(files: WEB.reject(Mailbox::MODULE)) do
      generate("Support")[0].error.to_s.should contain "shards update azu"
    end
  end
end
