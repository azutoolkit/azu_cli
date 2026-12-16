require "../../../spec_helper"

private DB_COMMANDS = %w[
  db:create db:drop db:migrate db:rollback db:seed db:reset db:status db:setup
  db:schema:load db:data:migrate db:migrations:verify db:validate
]

# Runs the CLI as `azu <args>` would, with the command's stdout captured.
private def run_cli(args : Array(String)) : Int32
  AzuCLI::CLI.new.run(args)
end

describe "the database commands' contract" do
  DB_COMMANDS.each do |name|
    it "#{name} refuses an option it does not know with exit code 2, before touching the database" do
      run_cli([name, "--no-such-option"]).should eq(2)
    end

    it "#{name} --help exits 0 without running" do
      run_cli([name, "--help"]).should eq(0)
    end
  end

  it "db:rollback refuses a mistyped --steps instead of rolling back one migration" do
    run_cli(["db:rollback", "--step", "2"]).should eq(2)
    run_cli(["db:rollback", "--steps", "two"]).should eq(2)
  end

  it "--env decides the inferred database name, whatever AZU_ENV says" do
    previous = {"DATABASE_URL", "AZU_DATABASE_URL", "AZU_DB_NAME", "DATABASE_NAME", "AZU_ENV"}.map { |key| {key, ENV[key]?} }
    begin
      {"DATABASE_URL", "AZU_DATABASE_URL", "AZU_DB_NAME", "DATABASE_NAME"}.each { |key| ENV.delete(key) }
      ENV["AZU_ENV"] = "production"
      command = AzuCLI::Commands::DB::Drop.new
      command.database_name.not_nil!.should end_with("_production")

      command.parse_args(["--env", "test"])

      command.environment.should eq("test")
      command.database_name.not_nil!.should end_with("_test")
    ensure
      previous.each { |(key, value)| value ? (ENV[key] = value) : ENV.delete(key) }
    end
  end

  it "keeps an explicit --database when --env follows it" do
    command = AzuCLI::Commands::DB::Drop.new
    command.parse_args(["--database", "ledger", "--env", "test"])

    command.database_name.should eq("ledger")
  end
end

private class Confirming < AzuCLI::Commands::Base
  def initialize
    super("confirming")
  end

  def execute : AzuCLI::Commands::Result
    confirmation("Drop everything?", false) || success
  end

  def assumed : AzuCLI::Commands::Result
    confirmation("Drop everything?", true) || success
  end
end

describe "AzuCLI::Commands::Base#confirmation" do
  it "is a usage error, not a wait on stdin, when there is no terminal" do
    STDIN.tty?.should be_false # the specs run without one

    result = Confirming.new.execute

    result.exit_code.should eq(2)
    result.error.should contain("--force")
  end

  it "goes on when the command was given --force" do
    Confirming.new.assumed.success?.should be_true
  end
end
