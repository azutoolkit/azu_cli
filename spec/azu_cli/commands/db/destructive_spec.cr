require "../../../spec_helper"

private NAMES = %w[DATABASE_URL AZU_DATABASE_URL AZU_DB_NAME DATABASE_NAME AZU_ENV CRYSTAL_ENV CQL_ALLOW_DESTRUCTIVE]

# A project with a SQLite database per environment, and *shell* as the only variables of the shell.
private def with_project(shell = {} of String => String, &)
  saved = NAMES.to_h { |name| {name, ENV[name]?} }
  dir = File.tempname("azu_destructive")
  Dir.mkdir_p(File.join(dir, "db"))
  Dir.mkdir_p(File.join(dir, "src", "db"))
  File.write(File.join(dir, "shard.yml"), "name: blog\nversion: 0.1.0\n")
  File.write(File.join(dir, "src", "db", "schema.cr"), "BlogDB = CQL::Schema.define(:blog, adapter: CQL::Adapter::SQLite, uri: \"\") do\nend\n")
  %w[development test production].each do |name|
    File.write(File.join(dir, ".env.#{name}"), "DATABASE_URL=sqlite3://./db/#{name}.db\n")
    File.write(File.join(dir, "db", "#{name}.db"), "")
  end
  File.write(File.join(dir, "db", "shell.db"), "")
  NAMES.each { |name| ENV.delete(name) }
  applied = AzuCLI::DotEnv.applied.dup
  AzuCLI::DotEnv.applied.clear
  shell.each { |name, value| ENV[name] = value }
  AzuCLI::DotEnv.warning_io = IO::Memory.new
  begin
    Dir.cd(dir) { yield }
  ensure
    AzuCLI::DotEnv.warning_io = STDERR
    AzuCLI::DotEnv.applied.clear.concat(applied)
    saved.each { |name, value| value ? (ENV[name] = value) : ENV.delete(name) }
    FileUtils.rm_rf(dir)
  end
end

private def azu(args : Array(String)) : Int32
  AzuCLI.load_project_env(args)
  AzuCLI::CLI.new.run(args)
end

describe "destroying a database" do
  {
    ["db:drop", "--force"], ["db:reset", "--force"], ["db:create", "--force"], ["db:schema:load", "--force", "--yes"],
  }.each do |args|
    it "#{args[0]} is refused in production without CQL_ALLOW_DESTRUCTIVE" do
      with_project do
        azu(args + ["--env", "production"]).should eq(1)
        File.exists?("db/production.db").should be_true
      end
    end

    it "#{args[0]} refuses --env when DATABASE_URL of the shell would send it to another database" do
      with_project({"DATABASE_URL" => "sqlite3://./db/shell.db"}) do
        azu(args + ["-etest"]).should eq(2)
        File.exists?("db/shell.db").should be_true
        File.exists?("db/test.db").should be_true
      end
    end
  end

  it "drops the database of the environment, however --env is written" do
    with_project do
      azu(["db:drop", "--force", "-etest"]).should eq(0)
      File.exists?("db/test.db").should be_false
      File.exists?("db/development.db").should be_true
    end
  end

  it "uses the shell's DATABASE_URL when --env is left out" do
    with_project({"DATABASE_URL" => "sqlite3://./db/shell.db"}) do
      azu(["db:drop", "--force"]).should eq(0)
      File.exists?("db/shell.db").should be_false
      File.exists?("db/development.db").should be_true
    end
  end

  it "db:schema:load --force asks before it drops the tables" do
    with_project do
      azu(["db:schema:load", "--force"]).should eq(2) # no terminal, no --yes
    end
  end

  it "db:schema:load does not take --force for a SQL file" do
    with_project do
      File.write("dump.sql", "SELECT 1;")
      azu(["db:schema:load", "--force", "--yes", "--file", "dump.sql"]).should eq(2)
    end
  end

  it "infers the database name from the project, not from the directory it is in" do
    with_project do
      Dir.glob(".env.*", match: File::MatchOptions::DotFiles).each { |file| File.delete(file) }
      command = AzuCLI::Commands::DB::Drop.new
      command.parse_args(["--env", "test"])
      command.database_name.should eq "blog_test"
      Dir.mkdir_p("src/initializers")
      File.write("src/initializers/cql.cr", %(url = ENV["DATABASE_URL"]? || "sqlite3://./db/shop_\#{ENV["CRYSTAL_ENV"]? || "development"}.db"\n))
      command = AzuCLI::Commands::DB::Drop.new
      command.parse_args(["--env", "test"])
      command.database_name.should eq "shop_test"
    end
  end
end
