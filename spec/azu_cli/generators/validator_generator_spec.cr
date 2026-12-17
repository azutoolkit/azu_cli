require "../../spec_helper"
require "teeplate"
require "file_utils"
require "compiler/crystal/formatter"

private def validator_source(name : String, record : String = "User") : String
  dir = File.tempname("azu_validator_render")
  AzuCLI::Generate::Validator.new(name, record).render(dir)
  File.read(File.join(dir, "#{name.underscore}.cr"))
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Generate::Validator do
  it "names the class and the file after the validator" do
    generator = AzuCLI::Generate::Validator.new("Email", "User")

    generator.name.should eq("Email")
    generator.record_type.should eq("User")
    generator.snake_case_name.should eq("email")
    generator.class_name.should eq("EmailValidator")
    AzuCLI::Generate::Validator.new("EmailValidator", "User").class_name.should eq("EmailValidatorValidator")
  end

  it "writes a validator that returns no errors until rules are written" do
    content = validator_source("Email")

    content.should start_with("class EmailValidator < Azu::Validator\n  getter :record\n\n  def initialize(@record : User)\n  end\n")
    content.should contain("  def valid? : Array(Schema::Error)\n    errors = [] of Schema::Error\n    # Custom logic here\n    errors\n  end\nend\n")
  end

  it "validates the record type given" do
    content = validator_source("Email", "Customer")

    content.should contain("def initialize(@record : Customer)")
    content.should contain("# if Customer.where(field: @record.field).exists?")
    content.should_not contain("User")
  end

  it "keeps the example patterns inside the class, as comments" do
    content = validator_source("Slug", "Post")

    content.should contain("  # Presence validation:\n")
    content.should contain("  # Range validation:\n")
    content.lines.select(&.includes?("Schema::Error.new")).each(&.should(start_with("  #")))
  end

  it "is written the way crystal tool format leaves it" do
    content = validator_source("Email")
    Crystal.format(content).should eq(content)
  end
end
