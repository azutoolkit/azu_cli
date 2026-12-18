require "../../../spec_helper"
require "file_utils"

describe AzuCLI::Commands::DB::Migrate do
  describe "#initialize" do
    it "has correct command name" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.name.should eq("db:migrate")
    end

    it "has correct description" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.description.should contain("migration")
    end

    it "has verbose set to false by default" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.verbose.should be_false
    end

    it "has dry_run set to false by default" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.dry_run.should be_false
    end
  end

  describe "option parsing" do
    it "parses --version option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["--version", "20241011000000"])

      command.version.should eq(20241011000000_i64)
    end

    it "parses -v short option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["-v", "12345"])

      command.version.should eq(12345_i64)
    end

    it "parses --verbose option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["--verbose"])

      command.verbose.should be_true
    end

    it "parses --dry-run option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["--dry-run"])

      command.dry_run.should be_true
    end

    it "parses --env option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["--env", "test"])

      command.environment.should eq("test")
    end

    it "parses -e short option" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["-e", "staging"])

      command.environment.should eq("staging")
    end

    it "parses multiple options" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.parse_args(["--verbose", "--dry-run", "--env", "test"])

      command.verbose.should be_true
      command.dry_run.should be_true
      command.environment.should eq("test")
    end
  end

  describe "schema file" do
    it "names the schema file" do
      command = AzuCLI::Commands::DB::Migrate.new
      command.schema_file_path.should eq("./src/db/schema.cr")
    end
  end

  describe "migration script generation" do
    it "generates script with relative paths" do
      command = AzuCLI::Commands::DB::Migrate.new

      # Call the test helper method
      script_path = command.test_create_migration_runner_script("up", nil, nil)

      # Read the generated script
      script_content = File.read(script_path)

      # Verify it contains relative paths
      script_content.should contain("require \"./src/db/schema.cr\"")
      script_content.should contain("require \"./src/db/migrations/*\"")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end

    it "generates script with PostgreSQL driver requirement" do
      command = AzuCLI::Commands::DB::Migrate.new

      # Call the test helper method
      script_path = command.test_create_migration_runner_script("up", nil, nil)

      # Read the generated script
      script_content = File.read(script_path)

      # Verify it contains PostgreSQL driver requirement
      script_content.should contain("require \"pg\"")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end

    it "generates script with correct CQL configuration" do
      command = AzuCLI::Commands::DB::Migrate.new

      script_path = command.test_create_migration_runner_script("up", nil, nil)
      script_content = File.read(script_path)

      # Verify CQL configuration is present
      script_content.should contain("CQL::MigratorConfig.new(auto_sync: false)")
      script_content.should contain(".migrator(config)")
      script_content.should_not contain("auto_sync: true")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end

    it "loads the initializers before the schema when the project has them" do
      dir = File.join(Dir.tempdir, "azu_migrate_spec_#{Random::Secure.hex(4)}")
      Dir.mkdir_p(File.join(dir, "src", "initializers"))
      Dir.mkdir_p(File.join(dir, "src", "db"))
      File.write(File.join(dir, "src", "initializers", "cql_config.cr"), "")
      File.write(File.join(dir, "src", "db", "schema.cr"), "BlogDB = Azu::CQL.schema :blog do\nend\n")

      begin
        Dir.cd(dir) do
          script_path = AzuCLI::Commands::DB::Migrate.new.test_create_migration_runner_script("up", nil, nil)
          script_content = File.read(script_path)
          File.delete(script_path)

          initializers = script_content.index("require \"./src/initializers/**\"")
          schema = script_content.index("require \"./src/db/schema.cr\"")
          azu = script_content.index("require \"azu\"\n")
          azu.should_not be_nil
          initializers.should_not be_nil
          schema.should_not be_nil
          azu.not_nil!.should be < initializers.not_nil!
          initializers.not_nil!.should be < schema.not_nil!
          script_content.should contain("migrator = BlogDB.migrator(config)")
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "regenerates an Azu-bridge schema file after migrating, under the bridge's own declaration" do
      dir = File.join(Dir.tempdir, "azu_migrate_spec_#{Random::Secure.hex(4)}")
      Dir.mkdir_p(File.join(dir, "src", "db"))
      File.write(File.join(dir, "src", "db", "schema.cr"), "BlogDB = Azu::CQL.schema :blog do\nend\n")

      begin
        Dir.cd(dir) do
          script_path = AzuCLI::Commands::DB::Migrate.new.test_create_migration_runner_script("up", nil, nil)
          script_content = File.read(script_path)
          File.delete(script_path)

          header = AzuCLI::Commands::Database.schema_file_header("BlogDB", "blog")
          header.should end_with("\nBlogDB = Azu::CQL.schema :blog do")
          script_content.should contain(%(CQL::MigratorConfig.new(schema_file_path: "src/db/schema.cr", schema_header: #{header.inspect})))
          script_content.should_not contain("auto_sync: false")
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "does not regenerate the schema file from a rollback test, nor with an installed cql that cannot write its declaration" do
      dir = File.join(Dir.tempdir, "azu_migrate_spec_#{Random::Secure.hex(4)}")
      Dir.mkdir_p(File.join(dir, "src", "db"))
      File.write(File.join(dir, "src", "db", "schema.cr"), "BlogDB = Azu::CQL.schema :blog do\nend\n")

      begin
        Dir.cd(dir) do
          command = AzuCLI::Commands::DB::Migrate.new
          rollback_test = command.test_create_test_rollback_script(20261218000001_i64)
          File.read(rollback_test).should contain("CQL::MigratorConfig.new(auto_sync: false)")
          File.delete(rollback_test)

          Dir.mkdir_p("lib/cql/src")
          File.write("lib/cql/src/migrator_config.cr", "class MigratorConfig\nend\n")
          up = command.test_create_migration_runner_script("up", nil, nil)
          File.read(up).should contain("CQL::MigratorConfig.new(auto_sync: false)")
          File.delete(up)

          File.write("lib/cql/src/migrator_config.cr", "getter schema_header : String?\n")
          up = command.test_create_migration_runner_script("up", nil, nil)
          File.read(up).should contain("schema_header:")
          File.delete(up)
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "leaves a schema file that is not declared with the bridge alone" do
      dir = File.join(Dir.tempdir, "azu_migrate_spec_#{Random::Secure.hex(4)}")
      Dir.mkdir_p(File.join(dir, "src", "db"))
      File.write(File.join(dir, "src", "db", "schema.cr"), "BlogDB = CQL::Schema.define(:blog, adapter: CQL::Adapter::SQLite, uri: \"sqlite3://x.db\") do\nend\n")

      begin
        Dir.cd(dir) do
          script_path = AzuCLI::Commands::DB::Migrate.new.test_create_migration_runner_script("up", nil, nil)
          script_content = File.read(script_path)
          File.delete(script_path)
          script_content.should contain("CQL::MigratorConfig.new(auto_sync: false)")
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end

    it "generates a script that prints the applied versions for drivers the CLI does not link" do
      command = AzuCLI::Commands::DB::Migrate.new
      script_path = command.test_applied_versions_script
      script_content = File.read(script_path)
      File.delete(script_path)

      script_content.should contain("migrator = ")
      script_content.should contain("migrator.applied_migrations.each")
      script_content.should contain("APPLIED")
    end

    it "generates script with version migration command" do
      command = AzuCLI::Commands::DB::Migrate.new

      script_path = command.test_create_migration_runner_script("up", 20241013000000_i64, nil)
      script_content = File.read(script_path)

      # Verify version-specific migration command
      script_content.should contain("migrator.up_to(20241013000000_i64)")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end

    it "generates script with steps migration command" do
      command = AzuCLI::Commands::DB::Migrate.new

      script_path = command.test_create_migration_runner_script("up", nil, 3)
      script_content = File.read(script_path)

      # Verify steps migration command
      script_content.should contain("migrator.up(3)")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end

    it "generates script with basic up migration command" do
      command = AzuCLI::Commands::DB::Migrate.new

      script_path = command.test_create_migration_runner_script("up", nil, nil)
      script_content = File.read(script_path)

      # Verify basic up command
      script_content.should contain("migrator.up\n")

      # Clean up
      File.delete(script_path) if File.exists?(script_path)
    end
  end
end
