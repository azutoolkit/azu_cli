require "../../spec_helper"
require "file_utils"

private def in_project(spec : String, &)
  root = File.join(Dir.tempdir, "azu-openapi-names-#{Random::Secure.hex(8)}")
  FileUtils.mkdir_p(root)
  File.write(File.join(root, "api.yaml"), spec)
  begin
    Dir.cd(root) { yield root }
  ensure
    FileUtils.rm_rf(root)
  end
end

private def spec_with(schemas : String = "", paths : String = "{}") : String
  <<-YAML
  openapi: 3.0.0
  info:
    title: Names
    version: 1.0.0
  paths: #{paths}
  components:
    schemas:
  #{schemas}
  YAML
end

private def written(root : String) : Array(String)
  Dir.glob(File.join(root, "**/*.cr")).map(&.lchop(root + "/")).sort!
end

describe AzuCLI::OpenAPI::Names do
  it "accepts type and member names, and refuses anything that is not one" do
    AzuCLI::OpenAPI::Names.constant("UserProfile", "Schema").should eq("UserProfile")
    AzuCLI::OpenAPI::Names.identifier("created_at", "Property").should eq("created_at")
    {"../escape", "User;system", "a/b", "", "1st", "x y"}.each do |name|
      expect_raises(AzuCLI::OpenAPI::Names::Invalid) { AzuCLI::OpenAPI::Names.constant(name, "Schema") }
      expect_raises(AzuCLI::OpenAPI::Names::Invalid) { AzuCLI::OpenAPI::Names.identifier(name, "Property") }
    end
  end

  it "reduces a description to one line of comment text" do
    AzuCLI::OpenAPI::Names.comment("A user\nsystem(\"id\")\r\nend").should eq("A user system(\"id\") end")
  end
end

describe "azu openapi:generate with names a specification should not have" do
  it "writes nothing outside src/models for a schema named like a path" do
    schemas = <<-YAML
        "../../../escaped":
          type: object
          properties:
            id:
              type: integer
    YAML
    in_project(spec_with(schemas)) do |root|
      expect_raises(AzuCLI::OpenAPI::Names::Invalid, /escaped/) do
        AzuCLI::OpenAPI::CodeGenerator.new("api.yaml").generate_models
      end
      written(root).should be_empty
      File.exists?(File.join(File.dirname(root), "escaped.cr")).should be_false
    end
  end

  it "keeps a multi-line schema description inside the comment" do
    schemas = <<-YAML
        User:
          type: object
          description: "A user\\nsystem(\\"touch injected\\")"
          properties:
            id:
              type: integer
    YAML
    in_project(spec_with(schemas)) do |root|
      AzuCLI::OpenAPI::CodeGenerator.new("api.yaml").generate_models

      source = File.read(File.join(root, "src/models/user.cr"))
      source.lines.select(&.includes?("system(")).each { |line| line.lstrip.should start_with("#") }
      source.should contain(%(# A user system("touch injected") model))
    end
  end

  it "refuses a property whose name is not an identifier" do
    schemas = <<-YAML
        User:
          type: object
          properties:
            "id : Int32; def boom":
              type: integer
    YAML
    in_project(spec_with(schemas)) do |root|
      expect_raises(AzuCLI::OpenAPI::Names::Invalid, /Property/) do
        AzuCLI::OpenAPI::CodeGenerator.new("api.yaml").generate_models
      end
      written(root).should be_empty
    end
  end

  it "turns a hyphenated path into an underscored resource" do
    paths = <<-YAML

      /user-profiles:
        get:
          operationId: listUserProfiles
          responses:
            "200":
              description: ok
    YAML
    in_project(spec_with("    {}", paths)) do |root|
      AzuCLI::OpenAPI::CodeGenerator.new("api.yaml").generate_endpoints

      written(root).should contain("src/endpoints/user_profiles/user_profiles_index_endpoint.cr")
    end
  end
end
