require "../../spec_helper"
require "file_utils"

describe AzuCLI::Validators::MigrationValidator do
  validate = ->(body : String) do
    dir = File.tempname("azu_migrations")
    Dir.mkdir_p(dir)
    File.write(File.join(dir, "20261218000001_create_posts.cr"),
      "class CreatePosts < CQL::Migration(20261218000001_i64)\n#{body}end\n")
    validator = AzuCLI::Validators::MigrationValidator.new(dir)
    validator.validate_all
    validator
ensure
  FileUtils.rm_rf(dir) if dir
  end

  it "accepts a reversible change without up or down" do
    validator = validate.call("  def change\n  end\n")
    validator.errors.should be_empty
    validator.warnings.should be_empty
  end

  it "still accepts up and down" do
    validator = validate.call("  def up\n  end\n\n  def down\n  end\n")
    validator.errors.should be_empty
    validator.warnings.should be_empty
  end

  it "warns about an up without a down" do
    validate.call("  def up\n  end\n").warnings.should eq(["Migration 20261218000001_create_posts should define 'down' method for rollback"])
  end

  it "refuses a migration with neither change nor up" do
    validate.call("").errors.should eq(["Migration 20261218000001_create_posts must define a 'change' method (or 'up' and 'down')"])
  end
end
