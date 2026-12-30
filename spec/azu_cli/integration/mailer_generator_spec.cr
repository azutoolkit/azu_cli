require "spec"
require "../../support/integration_helpers"

include IntegrationHelpers

# The installed azu decides what is generated, and `azu new` installs the latest release: stand in for one whose
# `azu/mail` has only *files*, or the answer changes when azu is released.
private def with_mail_module(project_path : String, files : Array(String)) : Nil
  directory = File.join(project_path, "lib/azu/src/azu/mail")
  FileUtils.rm_rf(directory)
  FileUtils.mkdir_p(directory)
  files.each { |file| File.write(File.join(directory, file), "") }
end

describe "Mailer Generator E2E" do
  it "generates a mailer, its templates and the mail initializer" do
    with_temp_project("testapp", "web") do |project_path|
      with_mail_module(project_path, ["mail.cr"])
      result = run_generator("generate mailer Welcome welcome reminder", project_path)
      result.success?.should be_true

      mailer = read_file(project_path, "src/mailers/welcome_mailer.cr").not_nil!
      mailer.should contain("class WelcomeMailer < Azu::Mailer")
      mailer.should contain("def reminder(to : String) : Azu::Mail::Message")
      file_exists?(project_path, "public/templates/mailers/welcome/reminder.html.jinja").should be_true
      file_exists?(project_path, "public/templates/mailers/welcome/reminder.text.jinja").should be_true
      file_exists?(project_path, "public/templates/mailers/layout.html.jinja").should be_true
      file_exists?(project_path, "spec/mailers/welcome_mailer_spec.cr").should be_true
      # this azu has no previews, so a preview class would not compile
      file_exists?(project_path, "src/mailers/previews").should be_false
      read_file(project_path, "src/initializers/mail.cr").not_nil!.should contain(%(require "azu/mail"))
      read_file(project_path, ".env.example").not_nil!.should contain("# MAIL_URL=")

      with_mail_module(project_path, ["mail.cr", "preview.cr"])
      run_generator("generate mailer Receipt sent", project_path).success?.should be_true
      read_file(project_path, "src/mailers/previews/receipt_mailer_preview.cr").not_nil!.should contain("Azu::Mail::Preview")
    end
  end

  it "refuses, writing nothing, when the installed azu has no azu/mail" do
    with_temp_project("testapp", "web") do |project_path|
      FileUtils.rm_rf(File.join(project_path, "lib/azu/src/azu/mail"))
      FileUtils.mkdir_p(File.join(project_path, "lib/azu/src/azu"))
      result = run_generator("generate mailer Welcome welcome", project_path)
      result.success?.should be_false
      (result.output + result.error).should contain("no `azu/mail`")
      file_exists?(project_path, "src/mailers/welcome_mailer.cr").should be_false
      file_exists?(project_path, "src/initializers/mail.cr").should be_false
    end
  end
end
