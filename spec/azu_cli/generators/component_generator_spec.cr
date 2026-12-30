require "../../spec_helper"
require "teeplate"
require "file_utils"
require "compiler/crystal/formatter"

private def component_source(name : String, properties = {} of String => String) : String
  dir = File.tempname("azu_component_render")
  AzuCLI::Generate::Component.new(name, properties).render(dir)
  File.read(File.join(dir, "#{name.underscore}.cr"))
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Generate::Component do
  it "names the class and the file after the component" do
    properties = {"count" => "int32", "user_id" => "int64"}
    generator = AzuCLI::Generate::Component.new("UserCounter", properties)

    generator.name.should eq("UserCounter")
    generator.properties.should eq(properties)
    generator.snake_case_name.should eq("user_counter")
    generator.class_name.should eq("UserCounterComponent")
    generator.has_properties?.should be_true
    AzuCLI::Generate::Component.new("Simple").has_properties?.should be_false
  end

  it "declares a property per field, with a default where the type has an obvious one" do
    generator = AzuCLI::Generate::Component.new("UserCounter", {"count" => "int32", "user_id" => "int64", "messages" => "array"})

    generator.property_declarations.should eq([
      "property count : Int32 = 0", "property user_id : Int64", "property messages : Array(String) = [] of String",
    ])
    generator.constructor_params.should eq("@count : Int32, @user_id : Int64, @messages : Array(String)")
  end

  it "maps field types to Crystal types" do
    generator = AzuCLI::Generate::Component.new("Test")

    {"string" => "String", "int32" => "Int32", "int64" => "Int64", "array" => "Array(String)",
     "hash" => "Hash(String, String)", "bool" => "Bool", "time" => "Time"}.each do |field, crystal|
      generator.crystal_type(field).should eq(crystal)
    end
  end

  it "writes a component with its properties and a constructor for them" do
    content = component_source("UserCounter", {"count" => "int32", "user_id" => "int64"})

    content.should start_with("class UserCounterComponent\n  include Azu::Component\n\n  property count : Int32 = 0\n  property user_id : Int64\n\n  def initialize(@count : Int32, @user_id : Int64)\n  end\n")
    content.should contain("  def content\n")
    content.should contain(%(text "UserCounterComponent"))
  end

  it "writes a component without properties, with an empty constructor" do
    content = component_source("Simple")

    content.should start_with("class SimpleComponent\n  include Azu::Component\n\n  def initialize\n  end\n\n  def content\n")
    content.should_not contain("property")
    content.should_not contain("initialize()")
  end

  it "is written the way crystal tool format leaves it" do
    [component_source("Simple"), component_source("Chat", {"messages" => "array", "current_user" => "string"})].each do |content|
      Crystal.format(content).should eq(content)
    end
  end

  it "makes a property nilable for a type with a ?, and refuses a type it does not know" do
    generator = AzuCLI::Generate::Component.new("Card", {"age" => "int32?", "owner" => "uuid"})
    generator.crystal_type("int32?").should eq("Int32?")
    generator.crystal_type("uuid").should eq("UUID")
    AzuCLI::Generate::Component.error_for({"age" => "int32?"}).should be_nil
    AzuCLI::Generate::Component.error_for({"price" => "money"}).to_s.should contain("Unsupported property type 'money'")
    AzuCLI::CLI.new.run(["generate", "component", "Card", "price:money"]).should eq(2)
  end
end
