require "../../spec_helper"
require "file_utils"

private def in_temp_dir(&)
  dir = File.tempname("azu-mailer-spec")
  Dir.mkdir_p(dir)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Generate::Mailer do
  it "names the mailer after what it mails about, with or without the Mailer suffix" do
    %w(User UserMailer user user_mailer).each do |name|
      generator = AzuCLI::Generate::Mailer.new(name)
      generator.camel_case_name.should eq("UserMailer")
      generator.snake_case_name.should eq("user_mailer")
      generator.template_folder.should eq("mailers/user")
    end
    AzuCLI::Generate::Mailer.new("OrderReceipt").camel_case_name.should eq("OrderReceiptMailer")
  end

  it "writes one method and two templates per email, welcome by default" do
    AzuCLI::Generate::Mailer.new("User").methods.should eq(["welcome"])

    generator = AzuCLI::Generate::Mailer.new("User", ["welcome", "password_reset", "welcome"])
    generator.methods.should eq(["welcome", "password_reset"])
    generator.files.keys.should eq [
      "src/mailers/user_mailer.cr",
      "public/templates/mailers/user/welcome.html.jinja",
      "public/templates/mailers/user/welcome.text.jinja",
      "public/templates/mailers/user/password_reset.html.jinja",
      "public/templates/mailers/user/password_reset.text.jinja",
      "src/mailers/previews/user_mailer_preview.cr",
      "spec/mailers/user_mailer_spec.cr",
    ]
  end

  it "writes a preview and a spec per email, and no preview for an azu that has none" do
    generator = AzuCLI::Generate::Mailer.new("User", ["password_reset"])
    generator.preview_source.should contain("class UserMailerPreview < Azu::Mail::Preview\n  def password_reset : Azu::Mail::Message\n")
    generator.spec_source.should contain(%(message.subject.should eq "Password reset"))
    older = AzuCLI::Generate::Mailer.new("User", previews: false)
    older.files.keys.should_not contain("src/mailers/previews/user_mailer_preview.cr")
    older.initializer_source.should_not contain("azu/mail/postmark")
  end

  it "shares one layout per body between the mailers, and leaves an edited one alone" do
    in_temp_dir do |dir|
      AzuCLI::Generate::Mailer.new("User").render(dir).should contain("public/templates/mailers/layout.html.jinja")
      layout = File.join(dir, "public/templates/mailers/layout.html.jinja")
      File.write(layout, "mine")
      AzuCLI::Generate::Mailer.new("User").render(dir, force: true)
      File.read(layout).should eq("mine")
      File.read(File.join(dir, "public/templates/mailers/user/welcome.html.jinja")).should start_with(%({% extends "mailers/layout.html.jinja" %}))
    end
  end

  it "builds on Azu::Mailer, without Carbon or placeholder renderers" do
    source = AzuCLI::Generate::Mailer.new("User", ["password_reset"]).mailer_source
    source.should contain("class UserMailer < Azu::Mailer")
    source.should contain("def password_reset(to : String) : Azu::Mail::Message")
    source.should contain(%(mail to: to, subject: "Password reset", template: "mailers/user/password_reset", data: {email: to}))
    source.should_not contain("Carbon")
    source.should_not contain("TODO")
  end

  it "mentions queued delivery only for a project with JoobQ" do
    AzuCLI::Generate::Mailer.new("User", async: true).mailer_source.should contain("deliver_later")
    AzuCLI::Generate::Mailer.new("User", async: false).mailer_source.should_not contain("deliver_later")
    AzuCLI::Generate::Mailer.new("User", async: true).initializer_source.should contain(%(# require "azu/mail/joobq"))
    AzuCLI::Generate::Mailer.new("User", async: false).initializer_source.should contain("azu generate joobq")
  end

  it "prints the recipient through the template engine, which escapes it in HTML" do
    generator = AzuCLI::Generate::Mailer.new("User")
    generator.html_template("welcome").should contain("{{ email }}")
    generator.html_template("welcome").should_not contain("| safe")
    generator.text_template("welcome").should contain("{% block content %}Welcome\n")
  end

  it "refuses names that would not be valid Crystal" do
    ["User Mailer", "1user", "User;system", "", "Mailer", "../user"].each do |name|
      expect_raises(ArgumentError) { AzuCLI::Generate::Mailer.new(name) }
    end
    ["Welcome", "pass-word", "1st", "a b", %(x"; system("id")), "end", "mail", "initialize"].each do |method|
      expect_raises(ArgumentError) { AzuCLI::Generate::Mailer.new("User", [method]) }
    end
  end

  it "writes the files and the initializer, once" do
    in_temp_dir do |dir|
      written = AzuCLI::Generate::Mailer.new("User").render(dir)
      written.should contain("src/initializers/mail.cr")
      File.read(File.join(dir, "src/initializers/mail.cr")).should contain(%(require "azu/mail"\n))
      File.read(File.join(dir, "src/mailers/user_mailer.cr")).should contain("class UserMailer < Azu::Mailer")
      File.exists?(File.join(dir, "public/templates/mailers/user/welcome.text.jinja")).should be_true

      File.write(File.join(dir, "src/initializers/mail.cr"), "# mine\n")
      AzuCLI::Generate::Mailer.new("Order").render(dir).should_not contain("src/initializers/mail.cr")
      File.read(File.join(dir, "src/initializers/mail.cr")).should eq("# mine\n")
    end
  end

  it "does not replace a mailer that exists unless forced" do
    in_temp_dir do |dir|
      AzuCLI::Generate::Mailer.new("User").render(dir)
      File.write(File.join(dir, "src/mailers/user_mailer.cr"), "# edited\n")
      expect_raises(ArgumentError, /already exist/) { AzuCLI::Generate::Mailer.new("User").render(dir) }
      File.read(File.join(dir, "src/mailers/user_mailer.cr")).should eq("# edited\n")
      AzuCLI::Generate::Mailer.new("User").render(dir, force: true)
      File.read(File.join(dir, "src/mailers/user_mailer.cr")).should contain("class UserMailer")
    end
  end
end
