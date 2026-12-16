require "../spec_helper"
require "../support/command_helpers"

include CommandHelpers

describe "AzuCLI::Utils.detect_schema_info" do
  it "reads the constant and the symbol of an Azu::CQL.schema" do
    in_tmp_project(files: {"src/db/schema.cr" => "BlogDB = Azu::CQL.schema :blog do\n  table :posts do\n  end\nend\n"}) do
      AzuCLI::Utils.detect_schema_info.should eq({"BlogDB", "blog"})
    end
  end

  it "reads a CQL::Schema.define constant and derives the symbol" do
    in_tmp_project(files: {"src/db/schema.cr" => "MyBlogDB = CQL::Schema.define(\n  :my_blog_db,\n  adapter: CQL::Adapter::Postgres,\n  uri: \"postgres://localhost/my_blog\") do\nend\n"}) do
      AzuCLI::Utils.detect_schema_info.should eq({"MyBlogDB", "my_blog_db"})
    end
  end

  it "falls back to AppDB without a schema file" do
    in_tmp_project do
      AzuCLI::Utils.detect_schema_info.should eq({"AppDB", "app_db"})
    end
  end

  it "falls back to AppDB when the file declares no schema" do
    in_tmp_project(files: {"src/db/schema.cr" => "# nothing here\n"}) do
      AzuCLI::Utils.detect_schema_info.should eq({"AppDB", "app_db"})
    end
  end
end
