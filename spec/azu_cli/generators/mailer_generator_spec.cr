require "../../spec_helper"
require "teeplate"

describe AzuCLI::Generate::Mailer do
  it "creates a mailer generator with name" do
    generator = AzuCLI::Generate::Mailer.new("UserMailer")

    generator.name.should eq("UserMailer")
    generator.snake_case_name.should eq("user")
    generator.camel_case_name.should eq("User")
    generator.async.should be_true
  end

  it "creates a mailer generator with custom methods" do
    methods = ["welcome", "password_reset", "confirmation"]
    generator = AzuCLI::Generate::Mailer.new("UserMailer", methods)

    generator.methods.should eq(methods)
  end

  it "creates a mailer generator with async disabled" do
    generator = AzuCLI::Generate::Mailer.new("UserMailer", [] of String, false)

    generator.async.should be_false
  end

  it "uses default method when none provided" do
    generator = AzuCLI::Generate::Mailer.new("NotificationMailer")

    generator.methods.should eq(["welcome"])
  end

  it "converts name to snake_case" do
    generator = AzuCLI::Generate::Mailer.new("UserNotificationMailer")

    generator.snake_case_name.should eq("user_notification")
  end

  it "converts name to camelCase" do
    generator = AzuCLI::Generate::Mailer.new("user_mailer")

    generator.camel_case_name.should eq("UserMailer")
  end

  describe "#mailer_methods" do
    it "generates mailer method definitions" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"])

      methods = generator.mailer_methods
      methods.should contain("def welcome(to email : Carbon::Address")
      methods.should contain("Message.new")
      methods.should_not contain("Carbon::Email.new")
      methods.should contain("Carbon::Address.new(from_name, from_email)")
      methods.should contain("text_body")
      methods.should contain("html_body")
    end

    it "generates multiple mailer methods" do
      methods_list = ["welcome", "password_reset"]
      generator = AzuCLI::Generate::Mailer.new("UserMailer", methods_list)

      methods = generator.mailer_methods
      methods.should contain("def welcome")
      methods.should contain("def password_reset")
    end

    it "includes template paths" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"])

      methods = generator.mailer_methods
      methods.should contain("user/welcome")
    end
  end

  describe "#async_methods" do
    it "generates async delivery methods when enabled" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"], true)

      async = generator.async_methods
      async.should contain("def welcome_later")
      async.should contain("UserMailerJob.enqueue(") # "UserMailer" and "User" both name UserMailer and its UserMailerJob
      async.should_not contain("perform_later")
    end

    it "returns empty string when async is disabled" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"], false)

      async = generator.async_methods
      async.should be_empty
    end

    it "generates async methods for all mailer methods" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", ["welcome", "confirmation"])

      async = generator.async_methods
      async.should contain("def welcome_later")
      async.should contain("def confirmation_later")
    end
  end

  describe "#adapter_config" do
    it "generates Carbon adapter configuration" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer")

      config = generator.adapter_config
      config.should contain("Carbon::DevAdapter")
      config.should contain("Carbon::SendGridAdapter")
      config.should contain("Carbon::SmtpAdapter")
    end
  end

  describe "#async_enabled?" do
    it "returns true when async is enabled" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", [] of String, true)

      generator.async_enabled?.should be_true
    end

    it "returns false when async is disabled" do
      generator = AzuCLI::Generate::Mailer.new("UserMailer", [] of String, false)

      generator.async_enabled?.should be_false
    end
  end

  describe "#template_names" do
    it "returns list of method names for templates" do
      methods = ["welcome", "confirmation", "password_reset"]
      generator = AzuCLI::Generate::Mailer.new("UserMailer", methods)

      generator.template_names.should eq(methods)
    end
  end

  describe "names" do
    it "does not double the Mailer suffix" do
      AzuCLI::Generate::Mailer.new("UserMailer").camel_case_name.should eq("User")
      AzuCLI::Generate::Mailer.new("User").job_class_name.should eq("UserMailerJob")
      AzuCLI::Generate::Mailer.new("UserMailer").job_class_name.should eq("UserMailerJob")
    end

    it "gives every mailer a queue of its own: a JoobQ queue runs one job class" do
      AzuCLI::Generate::Mailer.new("User").queue_name.should eq("user_mailer")
      AzuCLI::Generate::Mailer.new("OrderReceipt").queue_name.should eq("order_receipt_mailer")
    end
  end

  describe "#register_queue" do
    it "registers the job and its queue in the JoobQ initializer, once" do
      path = File.tempname("joobq", ".cr")
      File.write(path, "require \"joobq\"\n")
      begin
        generator = AzuCLI::Generate::Mailer.new("User")
        generator.register_queue(path).should be_true
        generator.register_queue(path).should be_true

        text = File.read(path)
        text.scan("JoobQ::QueueFactory.register_job_type(UserMailerJob)").size.should eq(1)
        text.should contain(%(JoobQ.config.queue_configs["user_mailer"] = {job_class_name: "UserMailerJob", workers: 1, throttle: nil}))
        text.should start_with("require \"joobq\"\n")
      ensure
        File.delete?(path)
      end
    end

    it "says so when the project has no JoobQ initializer" do
      AzuCLI::Generate::Mailer.new("User").register_queue("/nonexistent/joobq.cr").should be_false
    end
  end

  describe "rendering" do
    it "writes the mailer and its job when async is enabled" do
      dir = File.join(Dir.tempdir, "mailer_render_#{Random::Secure.hex(8)}")
      Dir.mkdir_p(dir)
      begin
        AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"], true).render(dir)

        File.exists?(File.join(dir, "src/mailers/user_mailer.cr")).should be_true
        File.exists?(File.join(dir, "src/jobs/user_mailer_job.cr")).should be_true
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "writes no job file when async is disabled (--skip job)" do
      dir = File.join(Dir.tempdir, "mailer_render_#{Random::Secure.hex(8)}")
      Dir.mkdir_p(dir)
      begin
        AzuCLI::Generate::Mailer.new("UserMailer", ["welcome"], false).render(dir)

        File.exists?(File.join(dir, "src/mailers/user_mailer.cr")).should be_true
        Dir.glob(File.join(dir, "src/jobs/*")).should be_empty
      ensure
        FileUtils.rm_rf(dir)
      end
    end
  end
end
