require "../../../spec_helper"
require "file_utils"

private class ProbedDatabase < AzuCLI::Commands::DB::Drop
  def url(name : String? = nil) : String
    database_connection_url(name)
  end

  def server_url : String
    server_connection_url
  end

  def task_script(task : AzuCLI::Commands::Database::DatabaseTask) : String
    database_task_script(task)
  end

  def run_task(task : AzuCLI::Commands::Database::DatabaseTask) : Bool
    run_database_task(task, "ledger")
  end

  def choose(name : String) : Nil
    select_database(name)
  end
end

private def with_database_url(url : String, &)
  keys = {"DATABASE_URL", "AZU_DATABASE_URL", "AZU_DB_NAME", "DATABASE_NAME"}
  previous = keys.map { |key| {key, ENV[key]?} }
  begin
    keys.each { |key| ENV.delete(key) }
    ENV["DATABASE_URL"] = url
    yield
  ensure
    previous.each { |(key, value)| value ? (ENV[key] = value) : ENV.delete(key) }
  end
end

describe "database connection URLs and identifiers" do
  it "keeps a password with @, / and : inside the credentials" do
    with_database_url("postgres://app%40corp:p%40ss%2Fw%3Ard@db.internal:5432/ledger") do
      command = ProbedDatabase.new

      uri = URI.parse(command.url)
      uri.host.should eq("db.internal")
      uri.user.should eq("app@corp")
      uri.password.should eq("p@ss/w:rd")
      uri.path.should eq("/ledger")
      URI.parse(command.server_url).host.should eq("db.internal")
    end
  end

  it "refuses to create or drop with an installed cql that has no CQL::Database tasks, before compiling anything" do
    dir = File.tempname("azu_old_cql")
    Dir.mkdir_p(File.join(dir, "lib/cql/src"))
    begin
      Dir.cd(dir) do
        with_database_url("postgres://u:p@localhost/ledger") do
          expect_raises(Exception, /cannot create or drop a database.*require cql `>= 1\.2\.1, < 2\.0`/) do
            ProbedDatabase.new.run_task(AzuCLI::Commands::Database::DatabaseTask::Create)
          end
          Dir.glob(".azu_db_*").should be_empty
        end
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "creates and drops through CQL, with the URL read from the environment" do
    create = AzuCLI::Commands::Database::DatabaseTask::Create
    drop = AzuCLI::Commands::Database::DatabaseTask::Drop
    with_database_url("postgres://u:secret@localhost/ledger") do
      ProbedDatabase.new.task_script(create).should contain("CQL::Database.create(url, adapter)")
      script = ProbedDatabase.new.task_script(drop)
      script.should contain(%(require "pg"))
      script.should contain("adapter = CQL::Adapter::Postgres")
      script.should contain("CQL::Database.drop(url, adapter, force: true)")
      script.should contain(%(url = ENV["AZU_TASK_DATABASE_URL"]))
      script.should_not contain("secret")
      script.should_not contain("ledger")
    end
    with_database_url("mysql://u:p@localhost/ledger") do
      ProbedDatabase.new.task_script(drop).should contain("CQL::Database.drop(url, adapter)\n")
      ProbedDatabase.new.task_script(drop).should contain("adapter = CQL::Adapter::MySql")
    end
  end

  it "keeps the options of DATABASE_URL, which say how to encrypt the connection" do
    with_database_url("mysql://u:p@db.internal/ledger?ssl-mode=required&connect_timeout=2") do
      ProbedDatabase.new.url.should eq("mysql://u:p@db.internal:3306/ledger?ssl-mode=required&connect_timeout=2")
      ProbedDatabase.new.url("other").should eq("mysql://u:p@db.internal:3306/other?ssl-mode=required&connect_timeout=2")
      ProbedDatabase.new.server_url.should eq("mysql://u:p@db.internal:3306/mysql?ssl-mode=required&connect_timeout=2")
    end
    with_database_url("postgres://u:p@db.internal/ledger?sslmode=verify-full") do
      ProbedDatabase.new.url.should eq("postgresql://u:p@db.internal:5432/ledger?sslmode=verify-full")
      ProbedDatabase.new.server_url.should eq("postgresql://u:p@db.internal:5432/postgres?sslmode=verify-full")
    end
  end

  it "logs in to MySQL with the driver the project requires" do
    dir = File.tempname("azu_mysql_driver")
    create = AzuCLI::Commands::Database::DatabaseTask::Create
    begin
      Dir.mkdir_p(File.join(dir, "src/initializers"))
      Dir.mkdir_p(File.join(dir, "lib/cql/src/cql"))
      File.write(File.join(dir, "lib/cql/src/cql/mysql.cr"), "")
      Dir.cd(dir) do
        with_database_url("mysql://u:p@localhost/ledger") do
          File.write("src/initializers/cql_config.cr", %(require "mysql"\n))
          ProbedDatabase.new.task_script(create).should contain(%(require "mysql"\n))
          AzuCLI::MySQLConnection.url("mysql://u:p@localhost/mysql").should eq("mysql://u:p@localhost/mysql")

          File.write("src/initializers/cql_config.cr", %(require "cql/mysql"\n))
          ProbedDatabase.new.task_script(create).should contain(%(require "cql/mysql"\n))
          ProbedDatabase.new.task_script(create).should contain("adapter = CQL::Adapter::MySql")
          AzuCLI::MySQLConnection.url("mysql://u:p@localhost/mysql").should eq("cql+mysql://u:p@localhost/mysql")
        end
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "refuses a --database that is not a plain name" do
    with_database_url("postgres://u:p@localhost/ledger") do
      command = ProbedDatabase.new
      ["x\"; DROP DATABASE postgres; --", "a b", "", "-rf", "a/b"].each do |name|
        expect_raises(ArgumentError, /Invalid database name/) { command.choose(name) }
      end
      command.choose("ledger_test-2.bak")
      command.database_name.should eq("ledger_test-2.bak")
    end
  end

  it "answers a bad --database with exit code 2" do
    AzuCLI::CLI.new.run(["db:drop", "--database", %(x"; DROP DATABASE y; --), "--force"]).should eq(2)
  end

  # The confirmation comes before the server is asked whether the database exists: a script that forgot --yes is
  # told so (exit code 2) whether or not the server answers. Nothing listens on port 1.
  it "asks for confirmation before it contacts the server" do
    with_database_url("postgres://u:p@127.0.0.1:1/ledger") do
      AzuCLI::CLI.new.run(["db:drop"]).should eq(2)
      AzuCLI::CLI.new.run(["db:drop", "--yes"]).should eq(1)
    end
  end
end
