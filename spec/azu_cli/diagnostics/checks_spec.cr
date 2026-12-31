require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

# Answers from a table instead of the machine.
private class FakeSystem < AzuCLI::Diagnostics::System
  getter calls = [] of String
  property reachable = true
  property free = true
  property denied = false

  def initialize(@commands : Hash(String, {Int32, String}) = {} of String => {Int32, String})
  end

  def capture(command : String, args : Array(String), chdir : String) : {Int32, String}?
    line = ([command] + args).join(" ")
    @calls << line
    @commands[line]?
  end

  def tcp_reachable?(host : String, port : Int32, timeout : Time::Span) : Bool
    @calls << "tcp #{host}:#{port}"
    reachable
  end

  def port_state(port : Int32) : AzuCLI::Diagnostics::PortState
    @calls << "bind #{port}"
    return AzuCLI::Diagnostics::PortState::Denied if denied
    free ? AzuCLI::Diagnostics::PortState::Free : AzuCLI::Diagnostics::PortState::InUse
  end
end

private GOOD_COMMANDS = {
  "crystal --version"                 => {0, "Crystal 1.22.1 [a3178c32b] (2026-09-01)\n\nLLVM: 20.1.8\n"},
  "shards --version"                  => {0, "Shards 0.19.1 (2025-01-01)\n"},
  "shards check"                      => {0, "Dependencies are satisfied\n"},
  "docker --version"                  => {0, "Docker version 27.0.0\n"},
  "git check-ignore -q .env"          => {0, ""},
  "git ls-files --error-unmatch .env" => {1, ""},
}

private def checks(root : String, env = {} of String => String, system = FakeSystem.new(GOOD_COMMANDS))
  AzuCLI::Diagnostics::Checks.new(root, ->(name : String) { env[name]? }, system)
end

describe AzuCLI::Diagnostics::Checks do
  describe "#infrastructure" do
    declared = {"src/initializers/infrastructure.cr" => <<-CRYSTAL}
      Azu.infrastructure do
        database :main, url: "DATABASE_URL", engine: :postgres # the one we had
        redis(:jobs, url: "REDIS_URL")
        # redis :old, url: "OLD_URL"
        secret "STRIPE_KEY"
      end
      CRYSTAL

    it "says nothing in a project that declares nothing" do
      in_tmp_project(files: {"src/app.cr" => "# Azu.infrastructure do\n#   secret \"X\"\n# end"}) { |dir| checks(dir).infrastructure.should be_nil }
    end

    it "names what is missing: a warning in development, a failure where the app refuses to start" do
      in_tmp_project(files: declared) do |dir|
        env = {"DATABASE_URL" => "postgres://app:hunter2@db/app", "REDIS_URL" => " "}
        check = checks(dir, env).infrastructure.should_not be_nil
        {check.status, check.message}.should eq({AzuCLI::Diagnostics::Status::Warn, "the app declares what is not set: REDIS_URL (redis jobs), STRIPE_KEY"})
        %w[staging production].each do |name|
          checks(dir, env.merge({"CRYSTAL_ENV" => name})).infrastructure.try(&.status).should eq AzuCLI::Diagnostics::Status::Fail
        end
      end
    end

    it "sees an address of another kind, and prints no value" do
      in_tmp_project(files: declared) do |dir|
        env = {"DATABASE_URL" => "mysql://app:hunter2@db/app", "REDIS_URL" => "rediss://:hunter2@cache", "STRIPE_KEY" => "hunter2"}
        check = checks(dir, env).infrastructure.should_not be_nil
        check.message.should eq "the address is of another kind than declared: DATABASE_URL (postgres main)"
        good = checks(dir, env.merge({"DATABASE_URL" => "postgresql://app:hunter2@db/app"}))
        good.infrastructure.try(&.status).should eq AzuCLI::Diagnostics::Status::Ok
        good.run.map(&.id).should contain "infrastructure"
        good.run.map(&.message).join.should_not contain "hunter2"
      end
    end

    it "does not show an address that was written in place of a name" do
      in_tmp_project(files: {"src/app.cr" => %(Azu.infrastructure { secret "postgres://app:hunter2@db" })}) { |dir| checks(dir).infrastructure.should be_nil }
    end
  end

  describe "#mail" do
    mailer = {"src/initializers/mail.cr" => %(require "azu/mail"\n# require "azu/mail/resend"\n)}

    it "says nothing in a project without azu/mail" do
      in_tmp_project(files: {"src/app.cr" => %(# require "azu/mail"\n)}) do |dir|
        checks(dir, {"MAIL_URL" => "nonsense"}).mail.should be_nil
        checks(dir).public_url.should be_nil
      end
    end

    it "accepts mail that is only recorded, but not in production or staging" do
      in_tmp_project(files: mailer) do |dir|
        [{} of String => String, {"MAIL_URL" => "log:"}, {"MAIL_URL" => "file:tmp/mails"}].each do |env|
          checks(dir, env).mail.not_nil!.status.ok?.should be_true
          checks(dir, env.merge({"CRYSTAL_ENV" => "production"})).mail.not_nil!.status.fail?.should be_true
          checks(dir, env.merge({"CRYSTAL_ENV" => "staging"})).mail.not_nil!.status.fail?.should be_true
        end
        checks(dir, {"MAIL_URL" => "smtp://u:p@h:587", "CRYSTAL_ENV" => "production"}).mail.not_nil!.status.ok?.should be_true
      end
    end

    it "asks for the provider's require, and never prints the value" do
      in_tmp_project(files: mailer) do |dir|
        check = checks(dir, {"MAIL_URL" => "resend:re_secret"}).mail.not_nil!
        check.status.fail?.should be_true
        check.to_s.should_not contain "re_secret"
        check.hint.to_s.should contain %(require "azu/mail/resend")
        unknown = checks(dir, {"MAIL_URL" => "hunter2:x"}).mail.not_nil!
        unknown.status.fail?.should be_true
        unknown.message.should_not contain "hunter2"
        File.write(File.join(dir, "src/initializers/mail.cr"), %(require "azu/mail"\nrequire "azu/mail/resend"\n))
        checks(dir, {"MAIL_URL" => "resend:re_secret"}).mail.not_nil!.status.ok?.should be_true
      end
    end

    it "wants PUBLIC_URL in production when the app builds links with it" do
      in_tmp_project(files: {"public/templates/mailers/user/welcome.html.jinja" => %({{ absolute_url("/") }})}) do |dir|
        checks(dir).public_url.not_nil!.status.ok?.should be_true
        checks(dir, {"CRYSTAL_ENV" => "production"}).public_url.not_nil!.status.fail?.should be_true
        checks(dir, {"CRYSTAL_ENV" => "production", "PUBLIC_URL" => "https://example.com"}).public_url.not_nil!.status.ok?.should be_true
      end
    end
  end

  describe "#storage" do
    storage = {"src/initializers/storage.cr" => %(require "azu/storage/cql"\n# require "azu/storage/s3"\n)}

    it "says nothing in a project without azu/storage" do
      in_tmp_project(files: {"src/app.cr" => %(# require "azu/storage"\n)}) do |dir|
        checks(dir, {"STORAGE_URL" => "nonsense"}).storage.should be_nil
      end
    end

    it "accepts a directory it can write to, there or not" do
      in_tmp_project(files: storage) do |dir|
        ["disk:storage", "disk:a/b/c", "disk:#{dir}/files", "memory:"].each do |url|
          checks(dir, {"STORAGE_URL" => url}).storage.not_nil!.status.ok?.should be_true
        end
        checks(dir).storage.not_nil!.status.ok?.should be_true
        checks(dir, {"STORAGE_URL" => "disk:"}).storage.not_nil!.status.fail?.should be_true
        File.write(File.join(dir, "taken"), "")
        checks(dir, {"STORAGE_URL" => "disk:taken/files"}).storage.not_nil!.message.should contain "is not a directory"
        Dir.exists?(File.join(dir, "storage")).should be_false
      end
    end

    it "wants a place that lasts and a secret in production and staging" do
      in_tmp_project(files: storage) do |dir|
        %w[production staging].each do |name|
          env = {"CRYSTAL_ENV" => name, "STORAGE_SECRET" => "hunter2"}
          checks(dir, env).storage.not_nil!.status.fail?.should be_true
          checks(dir, env.merge({"STORAGE_URL" => "memory:"})).storage.not_nil!.status.fail?.should be_true
          checks(dir, env.merge({"STORAGE_URL" => "disk:files"})).storage.not_nil!.status.ok?.should be_true
          without = checks(dir, {"CRYSTAL_ENV" => name, "STORAGE_URL" => "disk:files"}).storage.not_nil!
          without.message.should contain "STORAGE_SECRET is not set"
        end
      end
    end

    it "asks for the provider's require, and never prints the value" do
      in_tmp_project(files: storage) do |dir|
        check = checks(dir, {"STORAGE_URL" => "s3://private-bucket?region=x"}).storage.not_nil!
        check.status.fail?.should be_true
        check.to_s.should_not contain "private-bucket"
        check.hint.to_s.should contain %(require "azu/storage/s3")
        unknown = checks(dir, {"STORAGE_URL" => "hunter2:x"}).storage.not_nil!
        unknown.status.fail?.should be_true
        unknown.to_s.should_not contain "hunter2"
        File.write(File.join(dir, "src/initializers/storage.cr"), %(require "azu/storage/cql"\nrequire "azu/storage/s3"\n))
        checks(dir, {"STORAGE_URL" => "s3://private-bucket?region=x"}).storage.not_nil!.status.ok?.should be_true
      end
    end
  end

  describe "#mailbox" do
    routed = {"src/mailboxes/routes.cr" => %(# Which mailbox takes what\n#\n#   route "a@example.com", to: X\nAzu::Mailbox.routing do\n  route :all, to: X\nend\n)}
    # A comment first, as in the files `azu mailbox:install` writes.
    installed = routed.merge({"src/initializers/mailbox.cr" => %(# Mail people send\nrequire "azu/mailbox/ingress"\n# The worker\nrequire "azu/mailbox/joobq"\n# Takes mails\nAzu::App.default.routes { mount Azu::Mailbox.app, at: "/inbound" }\n)})
    password = "0123456789abcdef0123456789"

    it "says nothing in a project without azu/mailbox" do
      in_tmp_project(files: {"src/app.cr" => %(# require "azu/mailbox/cql"\n)}) { |dir| checks(dir).mailbox.should be_nil }
    end

    it "is content with a sender, routes and jobs, and prints no password" do
      in_tmp_project(files: installed) do |dir|
        check = checks(dir, {"CRYSTAL_ENV" => "production", "MAILBOX_RELAY_PASSWORD" => password}).mailbox.not_nil!
        check.status.ok?.should be_true
        "#{check.message}#{check.hint}".should_not contain password
        checks(dir, {"CRYSTAL_ENV" => "production", "MAILBOX_SES_TOPIC" => "arn:aws:sns:x"}).mailbox.not_nil!.status.ok?.should be_true
      end
    end

    it "fails in production, and warns elsewhere, when nobody may send mail" do
      in_tmp_project(files: installed) do |dir|
        checks(dir, {"CRYSTAL_ENV" => "production"}).mailbox.not_nil!.status.fail?.should be_true
        checks(dir).mailbox.not_nil!.status.warn?.should be_true
      end
      # An app that keeps mails by another way has no address to protect
      in_tmp_project(files: routed.merge({"src/a.cr" => %(require "azu/mailbox/cql"\nrequire "azu/mailbox/joobq"\n)})) do |dir|
        checks(dir, {"CRYSTAL_ENV" => "production"}).mailbox.not_nil!.status.ok?.should be_true
      end
    end

    it "fails in production for a password azu refuses as too short, without printing it" do
      in_tmp_project(files: installed) do |dir|
        check = checks(dir, {"CRYSTAL_ENV" => "production", "MAILBOX_POSTMARK_PASSWORD" => "hunter2"}).mailbox.not_nil!
        check.status.fail?.should be_true
        check.message.should contain "MAILBOX_POSTMARK_PASSWORD"
        "#{check.message}#{check.hint}".should_not contain "hunter2"
        checks(dir, {"MAILBOX_POSTMARK_PASSWORD" => "hunter2"}).mailbox.not_nil!.status.ok?.should be_true
      end
    end

    it "warns without routes, and without jobs" do
      env = {"MAILBOX_RELAY_PASSWORD" => password}
      in_tmp_project(files: installed.merge({"src/mailboxes/routes.cr" => "Azu::Mailbox.routing do\n  # route :all, to: X\nend\n"})) do |dir|
        checks(dir, env).mailbox.not_nil!.hint.to_s.should contain "azu generate mailbox"
      end
      in_tmp_project(files: installed.merge({"src/initializers/mailbox.cr" => %(require "azu/mailbox/ingress"\n)})) do |dir|
        check = checks(dir, env).mailbox.not_nil!
        check.status.warn?.should be_true
        check.hint.to_s.should contain "azu generate joobq"
      end
    end
  end

  describe "#storage_programs" do
    it "says nothing unless the app loads a module that runs one" do
      in_tmp_project(files: {"src/a.cr" => %(require "azu/storage/cql"\n# require "azu/storage/variants"\n)}) do |dir|
        checks(dir).storage_programs.should be_nil
      end
    end

    it "names the package of a missing program, and takes ImageMagick for vips" do
      in_tmp_project(files: {"src/a.cr" => %(require "azu/storage/previews"\n)}) do |dir|
        none = checks(dir, system: FakeSystem.new({} of String => {Int32, String})).storage_programs.not_nil!
        none.status.warn?.should be_true
        none.hint.to_s.should contain "libvips-tools poppler-utils ffmpeg"
        some = {"convert -version" => {0, ""}, "ffmpeg -version" => {0, ""}}
        check = checks(dir, system: FakeSystem.new(some)).storage_programs.not_nil!
        check.message.should contain "images of PDFs"
        check.hint.to_s.should_not contain "vips"
        checks(dir, system: FakeSystem.new(some.merge({"pdftoppm -v" => {0, ""}}))).storage_programs.not_nil!.status.ok?.should be_true
      end
    end
  end

  describe "#native" do
    it "asks for nothing without a desktop window" do
      in_tmp_project { |dir| checks(dir).native.should be_empty }
    end

    it "says what the window needs" do
      in_tmp_project(files: {"src-tauri/tauri.conf.json" => "{}"}) do |dir|
        missing = checks(dir).native
        missing.map(&.id).first(2).should eq %w[rust node]
        missing.all?(&.status.fail?).should be_true

        tools = {"cargo --version" => {0, "cargo 1.95.0"}, "node --version" => {0, "v22.1.0"}, "pkg-config --modversion webkit2gtk-4.1" => {0, "2.50.0"}}
        found = checks(dir, system: FakeSystem.new(GOOD_COMMANDS.merge(tools))).native
        found.first.status.ok?.should be_true
        found[1].hint.should eq "npm install"
      end
    end
  end

  describe "#crystal" do
    it "is ok at or above the shard.yml floor" do
      in_tmp_project do |dir|
        check = checks(dir).crystal

        check.status.ok?.should be_true
        check.message.should contain("1.22.1")
        check.hint.should be_nil
      end
    end

    it "fails below the floor, naming both versions and a hint" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS.merge({"crystal --version" => {0, "Crystal 1.21.0 [abc] (2025-01-01)\n"}}))
        check = checks(dir, system: system).crystal

        check.status.fail?.should be_true
        check.message.should contain("1.21.0")
        check.message.should contain("1.22.1")
        check.hint.to_s.should contain("install Crystal 1.22.1")
      end
    end

    it "reads floors written as a requirement, with two components, or not at all" do
      {"'< 2.0, >= 1.22'" => "1.22", "'>= 1.22.1, < 2.0'" => "1.22.1", "'< 2.0'" => nil, "1.22.1" => "1.22.1"}.each do |requirement, floor|
        in_tmp_project(shard_yml: "name: blog\nversion: 0.1.0\ncrystal: #{requirement}\n") do |dir|
          checks(dir).crystal_floor.should eq floor
        end
      end
      in_tmp_project(shard_yml: "name: blog\nversion: 0.1.0\ncrystal: '~> 1.22'\n") do |dir|
        checks(dir).crystal_floor.should eq "1.22"
        checks(dir).crystal.status.ok?.should be_true
      end
      in_tmp_project(shard_yml: "name: blog\nversion: 0.1.0\n") do |dir|
        checks(dir).crystal_floor.should be_nil
        checks(dir).crystal.message.should eq "Crystal 1.22.1"
      end
    end

    it "fails when crystal is not installed" do
      in_tmp_project do |dir|
        check = checks(dir, system: FakeSystem.new).crystal

        check.status.fail?.should be_true
        check.hint.to_s.should contain("crystal-lang.org")
      end
    end
  end

  describe "#shards and #dependencies" do
    it "reports the shards version" do
      in_tmp_project do |dir|
        checks(dir).shards.message.should eq "Shards 0.19.1 (2025-01-01)"
      end
    end

    it "fails when shards check says the installed shards differ" do
      in_tmp_project(files: {"shard.lock" => "version: 2.0\n"}) do |dir|
        system = FakeSystem.new(GOOD_COMMANDS.merge({"shards check" => {1, "Dependencies aren't satisfied"}}))
        check = checks(dir, system: system).dependencies

        check.status.fail?.should be_true
        check.hint.should eq "run 'shards install'"
      end
    end

    it "warns about a missing shard.lock and is ok when installed and locked" do
      in_tmp_project do |dir|
        checks(dir).dependencies.status.warn?.should be_true
      end
      in_tmp_project(files: {"shard.lock" => "version: 2.0\n"}) do |dir|
        checks(dir).dependencies.status.ok?.should be_true
      end
    end
  end

  describe "#database" do
    it "warns when DATABASE_URL is unset in a project that uses CQL, and is ok when the project has no database" do
      in_tmp_project do |dir|
        checks(dir).database.status.warn?.should be_true
      end
      in_tmp_project(shard_yml: "name: blog\nversion: 0.1.0\n") do |dir|
        checks(dir).database.status.ok?.should be_true
      end
    end

    it "checks that a SQLite file is writable, or that its directory is" do
      in_tmp_project(files: {"db/blog.db" => ""}) do |dir|
        checks(dir, {"DATABASE_URL" => "sqlite3://./db/blog.db?journal_mode=wal"}).database.status.ok?.should be_true
      end
      in_tmp_project(files: {"db/.keep" => ""}) do |dir|
        check = checks(dir, {"DATABASE_URL" => "sqlite3://./db/new.db"}).database
        check.status.warn?.should be_true
        check.hint.should eq "run 'azu db:setup'"
      end
      in_tmp_project do |dir|
        checks(dir, {"DATABASE_URL" => "sqlite3://./nowhere/new.db"}).database.status.fail?.should be_true
        checks(dir, {"DATABASE_URL" => "sqlite3::memory:"}).database.status.ok?.should be_true
      end
    end

    it "connects to a server with a timeout and never prints the password" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        check = checks(dir, {"DATABASE_URL" => "postgres://app:hunter2@db.internal:5433/blog"}, system).database

        check.status.ok?.should be_true
        check.message.should contain("postgres://db.internal:5433/blog")
        check.message.should_not contain("hunter2")
        check.message.should_not contain("app:")
        system.calls.should contain("tcp db.internal:5433")
      end
    end

    it "fails, without the password, when the server does not answer" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        system.reachable = false
        check = checks(dir, {"DATABASE_URL" => "mysql://root:hunter2@localhost/blog"}, system).database

        check.status.fail?.should be_true
        check.message.should contain("mysql://localhost:3306/blog")
        (check.message + check.hint.to_s).should_not contain("hunter2")
        check.message.should contain("3s")
      end
    end

    it "connects to an IPv6 literal without its brackets and prints it with them" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        check = checks(dir, {"DATABASE_URL" => "postgres://u:p@[::1]:5432/db"}, system).database

        check.status.ok?.should be_true
        system.calls.should contain("tcp ::1:5432")
        check.message.should contain("postgres://[::1]:5432/db")
      end
    end

    it "only warns for a unix socket URL, without connecting" do
      in_tmp_project do |dir|
        ["postgres:///db?host=/var/run/postgresql", "postgres://u:p@/db", "mysql://u@localhost/db?host=/tmp/mysql.sock"].each do |url|
          system = FakeSystem.new(GOOD_COMMANDS)
          check = checks(dir, {"DATABASE_URL" => url}, system).database

          check.status.warn?.should be_true
          system.calls.reject(&.starts_with?("git")).select(&.starts_with?("tcp")).should be_empty
        end
      end
    end

    it "prints neither the user nor any part of a password, however the URL is malformed" do
      leaks = {
        "postgres://app:12/tail-of-secret@db.internal:5432/blog" => ["app", "12", "tail-of-secret"],
        "postgres://app:p@ss-word@db.internal:5432/blog"         => ["app", "p@ss", "ss-word"],
        "postgres://app:p/ss@w/rd@db.internal/blog"              => ["app", "ss", "rd"],
        "jdoe-acct:secret-pass@db.internal/blog"                 => ["jdoe-acct", "secret-pass"],
        "myuser:hunter2@db.internal:5432/blog"                   => ["myuser", "hunter2"],
        "weird://alice:pw-x@db.internal/blog"                    => ["weird", "alice", "pw-x"],
      }
      leaks.each do |url, secrets|
        in_tmp_project do |dir|
          check = checks(dir, {"DATABASE_URL" => url}, FakeSystem.new(GOOD_COMMANDS)).database
          text = check.message + " " + check.hint.to_s

          secrets.each { |secret| text.should_not contain(secret) }
        end
      end
    end

    it "does not guess a host when an @ follows a ? or #, and never prints what follows it" do
      [
        "postgres://u@db.local/app?password=p@ss-leak",
        "postgres://u:p?w@ss-leak@db.local/app",
        "postgres://u:pw#frag@ss-leak@db.local/app",
        "postgres://u@db.local/app?application_name=a@b-leak",
      ].each do |url|
        in_tmp_project do |dir|
          system = FakeSystem.new(GOOD_COMMANDS)
          check = checks(dir, {"DATABASE_URL" => url}, system).database
          text = check.message + " " + check.hint.to_s

          check.status.warn?.should be_true
          text.should contain("percent-encode")
          ["ss-leak", "db.local", "b-leak", "u:p"].each { |piece| text.should_not contain(piece) }
          system.calls.select(&.starts_with?("tcp")).should be_empty
        end
      end
    end

    it "reads nothing from a URL without @ whose \":\" is followed by something that is no port" do
      {
        "postgres://leaky-user:12345678"      => ["leaky-user", "12345678"],
        "postgres://leaky-user:pw-secret/123" => ["leaky-user", "pw-secret"],
        "postgres://leaky-user:secret"        => ["leaky-user", "secret"],
        "postgres://leaky-user:0"             => ["leaky-user"],
        "postgres://leaky-user:70000/db"      => ["leaky-user"],
      }.each do |url, secrets|
        in_tmp_project do |dir|
          system = FakeSystem.new(GOOD_COMMANDS)
          check = checks(dir, {"DATABASE_URL" => url}, system).database
          text = check.message + " " + check.hint.to_s

          check.status.warn?.should be_true
          secrets.each { |secret| text.should_not contain(secret) }
          system.calls.select(&.starts_with?("tcp")).should be_empty
        end
      end
    end

    it "checks a plain host:port URL and fails, without echoing it, on a bad port after the @" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        checks(dir, {"DATABASE_URL" => "postgres://localhost:5432/db"}, system).database.status.ok?.should be_true
        system.calls.should contain("tcp localhost:5432")

        check = checks(dir, {"DATABASE_URL" => "postgres://u:p@db.local:99999/db"}, system).database
        check.status.fail?.should be_true
        (check.message + check.hint.to_s).should_not contain("99999")
      end
    end

    it "uses a query without an @ and the last @ before it" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        check = checks(dir, {"DATABASE_URL" => "postgres://u:p@ss@db.local:5432/app?application_name=web"}, system).database

        check.status.ok?.should be_true
        system.calls.should contain("tcp db.local:5432")
      end
    end

    it "still checks the host when the user and password are stripped from a malformed URL" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        check = checks(dir, {"DATABASE_URL" => "postgres://app:p@ss-word@db.internal:5432/blog"}, system).database

        check.status.ok?.should be_true
        check.message.should contain("postgres://db.internal:5432/blog")
        system.calls.should contain("tcp db.internal:5432")
      end
    end

    it "fails on a URL without a host" do
      in_tmp_project do |dir|
        checks(dir, {"DATABASE_URL" => "blog"}).database.status.fail?.should be_true
      end
    end
  end

  describe "#environment" do
    it "names the variables .env.example leaves blank that are not set, never their values" do
      files = {".env.example" => "PORT=4000\nCSRF_SECRET=\nSESSION_SECRET=\n# DATABASE_URL=\nAPI_TOKEN=\n"}
      in_tmp_project(files: files) do |dir|
        check = checks(dir, {"API_TOKEN" => "tok-123"}).environment

        check.status.warn?.should be_true
        check.message.should eq "not set: CSRF_SECRET"
        check.message.should_not contain("tok-123")
      end
    end

    it "expects SESSION_SECRET once authentication is generated, and fails in production" do
      files = {".env.example" => "CSRF_SECRET=\nSESSION_SECRET=\n", "src/initializers/session.cr" => ""}
      in_tmp_project(files: files) do |dir|
        checks(dir, {"CSRF_SECRET" => "x"}).environment.message.should eq "not set: SESSION_SECRET"
        checks(dir, {"CRYSTAL_ENV" => "production"}).environment.status.fail?.should be_true
      end
    end

    it "is ok when every blank variable is set, or there is no example" do
      in_tmp_project(files: {".env.example" => "CSRF_SECRET=\n"}) do |dir|
        checks(dir, {"CSRF_SECRET" => "x"}).environment.status.ok?.should be_true
      end
      in_tmp_project do |dir|
        checks(dir).environment.status.ok?.should be_true
      end
    end
  end

  describe "#secrets" do
    it "warns about short or placeholder secrets without printing them" do
      in_tmp_project do |dir|
        check = checks(dir, {"CSRF_SECRET" => "changeme", "SESSION_SECRET" => Random::Secure.hex(32)}).secrets

        check.status.warn?.should be_true
        check.message.should contain("CSRF_SECRET")
        check.message.should_not contain("SESSION_SECRET")
        check.message.should_not contain("changeme")
      end
    end

    it "is ok for long random secrets and for secrets that are not set" do
      in_tmp_project do |dir|
        checks(dir, {"CSRF_SECRET" => Random::Secure.hex(32)}).secrets.status.ok?.should be_true
        checks(dir).secrets.status.ok?.should be_true
      end
    end

    it "flags a secret written into the source, and fails in production" do
      in_tmp_project(files: {"src/blog.cr" => %(config.secret = "a-literal-secret"\n)}) do |dir|
        check = checks(dir, {"CRYSTAL_ENV" => "production"}).secrets

        check.status.fail?.should be_true
        check.message.should contain("src/blog.cr")
        check.message.should_not contain("a-literal-secret")
      end
    end

    it "accepts secrets read from the environment in the source" do
      in_tmp_project(files: {"src/blog.cr" => %(config.secret = ENV["SESSION_SECRET"]?.presence || ""\n)}) do |dir|
        checks(dir).secrets.status.ok?.should be_true
      end
    end
  end

  describe "#port" do
    it "is ok when the port is free, default 4000, and warns when it is taken" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        checks(dir, system: system).port.message.should eq "port 4000 is free"
        system.calls.should contain("bind 4000")

        system.free = false
        check = checks(dir, {"PORT" => "8080"}, system).port
        check.status.warn?.should be_true
        check.message.should contain("8080")
      end
    end

    it "is ok when the port is taken while azu dev's dashboard runs the check (its own app holds it)" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        system.free = false
        check = checks(dir, {"AZU_CONTROL" => "1"}, system).port
        check.status.ok?.should be_true
        check.message.should eq "port 4000 is in use by the app azu dev runs"
      end
    end

    it "says so when a port below 1024 is not allowed, instead of calling it in use" do
      in_tmp_project do |dir|
        system = FakeSystem.new(GOOD_COMMANDS)
        system.denied = true
        check = checks(dir, {"PORT" => "80"}, system).port
        check.status.warn?.should be_true
        check.message.should contain("cannot be used")
        check.message.should_not contain("in use")
      end
    end

    it "fails on a PORT that is not a port" do
      in_tmp_project do |dir|
        ["abc", "0", "70000"].each { |value| checks(dir, {"PORT" => value}).port.status.fail?.should be_true }
      end
    end
  end

  describe "#docker" do
    it "is ok when installed, and when absent unless the project has a Dockerfile" do
      in_tmp_project do |dir|
        checks(dir).docker.message.should eq "docker is installed"
        checks(dir, system: FakeSystem.new).docker.status.ok?.should be_true
      end
      in_tmp_project(files: {"Dockerfile" => "FROM scratch\n"}) do |dir|
        checks(dir, system: FakeSystem.new).docker.status.warn?.should be_true
      end
    end
  end

  describe "#agents" do
    it "is ok without AGENTS.md, and says how to get one" do
      in_tmp_project do |dir|
        check = checks(dir).agents

        check.status.ok?.should be_true
        check.message.should contain("azu agents:init")
      end
    end

    it "is ok with AGENTS.md" do
      in_tmp_project(files: {"AGENTS.md" => "# Agents\n"}) do |dir|
        checks(dir).agents.message.should eq("AGENTS.md is present")
      end
    end

    it "warns when .mcp.json starts a server that is not installed" do
      mcp = %({"mcpServers": {"azu": {"command": "azu-mcp", "args": ["serve"]}}})
      in_tmp_project(files: {"AGENTS.md" => "# Agents\n", ".mcp.json" => mcp}) do |dir|
        check = checks(dir).agents

        check.status.warn?.should be_true
        check.message.should contain("azu-mcp")
        check.hint.to_s.should contain("azu mcp setup")
      end
    end

    it "is ok when the server of .mcp.json is found" do
      mcp = %({"mcpServers": {"azu": {"command": "azu-mcp", "args": ["serve"]}}})
      lookup = "sh -c command -v \"$1\" sh azu-mcp"
      found = GOOD_COMMANDS.merge({lookup => {0, "/usr/local/bin/azu-mcp\n"}})
      in_tmp_project(files: {"AGENTS.md" => "# Agents\n", ".mcp.json" => mcp}) do |dir|
        check = checks(dir, system: FakeSystem.new(found)).agents

        check.status.ok?.should be_true
        check.message.should contain("azu-mcp")
      end
    end

    it "ignores a .mcp.json it cannot read or that has no azu server" do
      in_tmp_project(files: {".mcp.json" => "{not json"}) do |dir|
        checks(dir).agents.status.ok?.should be_true
      end
      in_tmp_project(files: {".mcp.json" => %({"mcpServers": {"other": {"command": "x"}}})}) do |dir|
        checks(dir).agents.status.ok?.should be_true
      end
    end
  end

  describe "#gitignore" do
    it "is ok without a .env, and when git ignores it" do
      in_tmp_project do |dir|
        checks(dir).gitignore.message.should eq "no .env file"
      end
      in_tmp_project(files: {".env" => "A=1\n"}) do |dir|
        checks(dir).gitignore.status.ok?.should be_true
      end
    end

    it "fails when .env is not ignored, and when it is tracked" do
      in_tmp_project(files: {".env" => "A=1\n"}) do |dir|
        not_ignored = FakeSystem.new(GOOD_COMMANDS.merge({"git check-ignore -q .env" => {1, ""}}))
        check = checks(dir, system: not_ignored).gitignore
        check.status.fail?.should be_true
        check.hint.should eq "add '.env' to .gitignore"

        tracked = FakeSystem.new(GOOD_COMMANDS.merge({"git ls-files --error-unmatch .env" => {0, ".env"}}))
        checks(dir, system: tracked).gitignore.message.should eq ".env is tracked by git"
      end
    end

    it "falls back to .gitignore outside a git repository" do
      outside = GOOD_COMMANDS.merge({"git check-ignore -q .env" => {128, "fatal: not a git repository"}})
      in_tmp_project(files: {".env" => "A=1\n", ".gitignore" => "/lib/\n.env\n"}) do |dir|
        checks(dir, system: FakeSystem.new(outside)).gitignore.status.ok?.should be_true
      end
      in_tmp_project(files: {".env" => "A=1\n", ".gitignore" => "/lib/\n"}) do |dir|
        checks(dir, system: FakeSystem.new(outside)).gitignore.status.fail?.should be_true
      end
    end
  end

  describe "#run" do
    it "runs every check once, in order, with ids" do
      in_tmp_project do |dir|
        checks(dir).run.map(&.id).should eq %w(crystal shards dependencies database env secrets port docker gitignore agents)
      end
    end
  end
end
