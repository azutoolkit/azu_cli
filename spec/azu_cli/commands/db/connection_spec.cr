require "../../../spec_helper"

private class ProbedDatabase < AzuCLI::Commands::DB::Drop
  def url(name : String? = nil) : String
    database_connection_url(name)
  end

  def server_url : String
    server_connection_url
  end

  def quoted(name : String) : String
    quoted_database(name)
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

  it "quotes the database name as an identifier of the adapter" do
    with_database_url("postgres://u:p@localhost/ledger") do
      ProbedDatabase.new.quoted(%(a"b)).should eq(%("a""b"))
    end
    with_database_url("mysql://u:p@localhost/ledger") do
      ProbedDatabase.new.quoted("a`b").should eq("`a``b`")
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
