require "../../../spec_helper"
require "file_utils"

private def project(files : Hash(String, String), &)
  root = File.join(Dir.tempdir, "azu-seeds-#{Random::Secure.hex(8)}")
  files.each do |path, content|
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end
  begin
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

private alias Seeds = AzuCLI::Commands::DB::Seeds

describe AzuCLI::Commands::DB::Seeds do
  it "runs src/db/seed.cr first, then the environment's seeds, then the shared ones, each by name" do
    files = {
      "src/db/seed.cr"                      => "puts 1\n",
      "src/db/seeds/development/20_b.cr"    => "",
      "src/db/seeds/development/10_a.cr"    => "",
      "src/db/seeds/shared/05_countries.cr" => "",
      "src/db/seeds/test/01_fixtures.cr"    => "",
    }
    project(files) do |root|
      Seeds.new("development", root).entries.map(&.name).should eq(%w[seed 10_a 20_b 05_countries])
      Seeds.new("test", root).entries.map(&.name).should eq(%w[seed 01_fixtures 05_countries])
    end
  end

  it "leaves out a src/db/seed.cr that holds only comments, as `azu new` writes it" do
    project({"src/db/seed.cr" => "# Legacy seed entry point\n\n  # nothing yet\n"}) do |root|
      Seeds.new("development", root).entries.should be_empty
    end
  end

  it "leaves out a file whose name could not be written into SQL or Crystal" do
    project({"src/db/seeds/shared/it's.cr" => "", "src/db/seeds/shared/ok.cr" => ""}) do |root|
      Seeds.new("development", root).entries.map(&.name).should eq(["ok"])
    end
  end

  it "keeps the environment's seed when a shared one has the same name" do
    project({"src/db/seeds/development/users.cr" => "", "src/db/seeds/shared/users.cr" => ""}) do |root|
      entries = Seeds.new("development", root).entries

      entries.size.should eq(1)
      entries.first.path.should contain("/development/")
    end
  end

  it "writes a script that requires each seed after the project and records it after it ran" do
    entries = [Seeds::Entry.new("10_a", "src/db/seeds/development/10_a.cr"), Seeds::Entry.new("20_b", "./src/db/seeds/shared/20_b.cr")]
    script = Seeds.run_script("require \"./src/db/schema.cr\"\nAZU_SEED_SCHEMA = BlogDB", entries)

    lines = script.lines
    lines.first.should eq(%(require "./src/db/schema.cr"))
    lines.index!(%(require "./src/db/seeds/development/10_a.cr")).should be < lines.index!(%(puts "SEEDED 10_a"))
    lines.index!(%(puts "SEEDED 10_a")).should be < lines.index!(%(require "./src/db/seeds/shared/20_b.cr"))
    script.should contain("CREATE TABLE IF NOT EXISTS seed_versions")
    script.should contain("INSERT INTO seed_versions (seed_name, executed_at) VALUES ('20_b'")
  end

  it "reads the names of the seeds that ran from a script's output" do
    Seeds.seeded("compiling\nSEEDED 10_a\nsome output\nSEEDED 20_b\n").should eq(%w[10_a 20_b])
    Seeds.seeded("").should be_empty
  end

  it "asks the project for the recorded seeds in the status script" do
    script = Seeds.status_script("AZU_SEED_SCHEMA = BlogDB")

    script.should contain("SELECT seed_name FROM seed_versions")
    script.should contain(%q(puts "SEEDED #{rows.read(String)}"))
  end
end

describe AzuCLI::Commands::DB::Seed do
  it "refuses --only for a seed that does not exist, with exit code 2" do
    project({"src/db/seeds/development/users.cr" => "", "db/app.db" => ""}) do |root|
      Dir.cd(root) do
        previous = ENV["DATABASE_URL"]?
        ENV["DATABASE_URL"] = "sqlite3://./db/app.db"
        begin
          command = AzuCLI::Commands::DB::Seed.new
          command.parse_args(["--env", "development", "--only", "users,posts"])
          result = command.execute

          result.exit_code.should eq(2)
          result.error.should contain("No such seed: posts")
        ensure
          previous ? (ENV["DATABASE_URL"] = previous) : ENV.delete("DATABASE_URL")
        end
      end
    end
  end

  it "lists the seed files without compiling anything" do
    project({"src/db/seeds/development/users.cr" => "", "db/app.db" => ""}) do |root|
      Dir.cd(root) do
        previous = ENV["DATABASE_URL"]?
        ENV["DATABASE_URL"] = "sqlite3://./db/app.db"
        begin
          output = IO::Memory.new
          command = AzuCLI::Commands::DB::Seed.new
          command.stdout = output
          command.parse_args(["--env", "development", "--list"])

          command.execute.success?.should be_true
          output.to_s.should eq("users\t./src/db/seeds/development/users.cr\n")
        ensure
          previous ? (ENV["DATABASE_URL"] = previous) : ENV.delete("DATABASE_URL")
        end
      end
    end
  end
end
