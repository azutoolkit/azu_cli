require "../../../spec_helper"
require "file_utils"

describe AzuCLI::Commands::OpenAPI::Generate do
  describe "#initialize" do
    it "has correct command name" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.name.should eq("openapi:generate")
    end

    it "has correct description" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.description.should contain("OpenAPI specification")
    end

    it "has default spec_path as empty string" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.spec_path.should eq("")
    end

    it "has force set to false by default" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.force.should be_false
    end

    it "has models_only set to false by default" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.models_only.should be_false
    end

    it "has endpoints_only set to false by default" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.endpoints_only.should be_false
    end
  end

  describe "option parsing" do
    it "parses --spec option" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.parse_args(["--spec", "openapi.yaml"])

      command.spec_path.should eq("openapi.yaml")
    end

    it "parses --force option" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.parse_args(["--force"])

      command.force.should be_true
    end

    it "parses --models-only option" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.parse_args(["--models-only"])

      command.models_only.should be_true
    end

    it "parses --endpoints-only option" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.parse_args(["--endpoints-only"])

      command.endpoints_only.should be_true
    end

    it "parses multiple options" do
      command = AzuCLI::Commands::OpenAPI::Generate.new
      command.parse_args(["--spec", "api.yaml", "--force", "--models-only"])

      command.spec_path.should eq("api.yaml")
      command.force.should be_true
      command.models_only.should be_true
    end
  end

  describe "#execute" do
    it "formats the files it writes and leaves a kept one alone" do
      dir = File.tempname("azu_openapi_format")
      Dir.mkdir_p(File.join(dir, "src/models"))
      specification = File.expand_path("spec/fixtures/generators/openapi.yaml")
      begin
        Dir.cd(dir) do
          kept = "struct   Invoice\nend\n"
          File.write("src/models/invoice.cr", kept)
          command = AzuCLI::Commands::OpenAPI::Generate.new
          command.parse_args([specification])
          command.execute.success?.should be_true

          File.read("src/models/invoice.cr").should eq(kept)
          written = Dir.glob("src/{endpoints,requests,pages}/**/*.cr")
          written.should_not be_empty
          Process.run("crystal", ["tool", "format", "--check"] + written).success?.should be_true
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "keeps the files when they cannot be formatted" do
      AzuCLI::OpenAPI::SourceFile.format(["src/models/user.cr"], crystal: "no-such-crystal").should be_false
      AzuCLI::OpenAPI::SourceFile.format([] of String, crystal: "no-such-crystal").should be_true
    end
  end

  describe "#show_help" do
    it "names the command and its options in the generated help" do
      text = AzuCLI::Commands::OpenAPI::Generate.new.help_text
      text.should contain("Usage: azu openapi:generate")
      text.should contain("--help")
    end
  end
end
