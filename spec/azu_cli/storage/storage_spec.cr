require "../../spec_helper"
require "../../support/command_helpers"

include CommandHelpers

private alias Storage = AzuCLI::Storage

private AZU     = {Storage::MODULE => "", Storage::REPORTS => "class_property storage_kept"}
private PROJECT = AZU.merge({"src/blog.cr" => "puts 1\n", "src/initializers/storage.cr" => %(require "azu/storage/cql"\n)})
private STATUS  = {services: [{name: "disk", kind: "Service::Disk", main: true, durable: true}, {name: "old", kind: "Memory", main: false, durable: false}],
                   files: 3, bytes: 2048, unattached: 1}

private def ask(command, answer, args = [] of String, code = 0) : {AzuCLI::Commands::Result, String, Array(JSON::Any)}
  asked = [] of JSON::Any
  command.runner = Storage::Runner.new do |_command, _args, env|
    env = env.not_nil!
    asked << JSON.parse(env[Storage::REQUEST].to_s)
    File.write(env[Storage::OUTPUT].to_s, answer.to_json) if code.zero?
    {"undefined constant Foo\n", code}
  end
  result, output = run_command(command, args)
  {result, output, asked}
end

private def status(answer, args = [] of String, code = 0)
  ask(AzuCLI::Commands::StorageStatus.new, answer, args, code)
end

private def purge(answer, args = [] of String)
  ask(AzuCLI::Commands::StoragePurge.new, answer, args)
end

private def purged(failed = 0)
  {ok: true, purge: {files: 1, bytes: 2048, failed: failed}}
end

describe AzuCLI::Commands::StorageStatus do
  it "says where files are, how many, and how many no record has" do
    in_tmp_project(files: PROJECT) do
      result, output, asked = status({ok: true, status: STATUS})
      result.exit_code.should eq 0
      output.should eq "disk  Disk  (new files go here)\nold  Memory  (older files, lost when the app stops)\n3 files, 2.0KiB; 1 not attached to a record\n"
      asked.should eq [JSON.parse(%({"action": "status"}))]
      _, output, _ = status({ok: true, status: STATUS.merge({variants: 2})})
      output.should contain "3 files, 2.0KiB, 2 of them variants; 1 not attached to a record"
      _, output, _ = status({ok: true, status: STATUS}, ["--json"])
      JSON.parse(output).should eq JSON.parse({v: 1, status: STATUS}.to_json)
    end
  end

  it "passes on what the app or the compiler said, and leaves no file" do
    in_tmp_project(files: PROJECT) do
      result, _, _ = status({ok: false, error: "no such table: azu_storage_blobs"})
      result.exit_code.should eq 1
      result.error.to_s.should contain "azu db:migrate"
      result, _, _ = status(nil, code: 1)
      result.exit_code.should eq 1
      result.error.to_s.should contain "undefined constant Foo"
      Dir.glob("tmp_storage_*").should be_empty
    end
  end

  it "refuses before it compiles: a wrong call, an older azu, an app without storage" do
    {
      {PROJECT, ["x"], 2, "no arguments"},
      {PROJECT.reject(Storage::MODULE), [] of String, 1, "shards update azu"},
      {PROJECT.merge({Storage::REPORTS => ""}), [] of String, 1, "azu 1.33.0"},
      {PROJECT.reject("src/initializers/storage.cr"), [] of String, 1, "azu storage:install"},
    }.each do |files, args, code, message|
      in_tmp_project(files: files) do
        result, _, asked = status({ok: true}, args)
        result.exit_code.should eq code
        result.error.to_s.should contain message
        asked.should be_empty
      end
    end
  end
end

describe AzuCLI::Commands::StoragePurge do
  it "deletes only with --yes when there is no terminal, and --dry-run only counts" do
    in_tmp_project(files: PROJECT) do
      result, _, asked = purge(purged)
      result.exit_code.should eq 2
      asked.should be_empty
      result, output, asked = purge(purged, ["--dry-run"])
      result.exit_code.should eq 0
      output.should eq "Would delete 1 file, 2.0KiB\n"
      asked.first.should eq JSON.parse(%({"action": "purge", "older_than_hours": 48, "dry_run": true}))
      result, output, asked = purge(purged, ["--yes", "--older-than", "168"])
      result.exit_code.should eq 0
      output.should eq "Deleted 1 file, 2.0KiB\n"
      asked.first.should eq JSON.parse(%({"action": "purge", "older_than_hours": 168, "dry_run": false}))
    end
  end

  it "answers one document with --json, and exits 1 when the service kept a file" do
    in_tmp_project(files: PROJECT) do
      result, output, _ = purge(purged(failed: 2), ["--yes", "--json"])
      JSON.parse(output).should eq JSON.parse(%({"v": 1, "dry_run": false, "purge": {"files": 1, "bytes": 2048, "failed": 2}}))
      result.exit_code.should eq 1
      result.error.to_s.should contain "2 files"
    end
  end

  it "refuses an age that is not a number of hours" do
    in_tmp_project(files: PROJECT) do
      %w[0 -5 x 1.5 99999999].each do |hours|
        result, _, asked = purge(purged, ["--yes", "--older-than=#{hours}"])
        result.exit_code.should eq 2
        asked.should be_empty
      end
    end
  end
end

describe AzuCLI::Commands::StorageInstall do
  schema = {"src/db/schema.cr" => "BlogDB = Azu::CQL.schema :blog_db do\nend\n", ".env" => "PORT=4000\n", ".env.example" => "PORT=4000\n",
            ".gitignore" => "/lib/\n", ".dockerignore" => "lib\n"}

  it "writes the tables, the initializer and the settings, and prints no secret" do
    in_tmp_project(files: AZU.merge(schema).merge({"Dockerfile" => "FROM x\nUSER app\nCMD [\"app\"]\n"})) do
      result, output = run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      result.exit_code.should eq 0
      File.read("src/initializers/storage.cr").should contain "Azu::Storage.bind(BlogDB)"
      migration = Dir.glob("src/db/migrations/*_create_azu_storage.cr").first
      File.read(migration).should contain "CQL::Migration(#{File.basename(migration).split('_').first}_i64)"
      secret = File.read(".env").match!(/^STORAGE_SECRET=([0-9a-f]{64})$/m)[1]
      output.should_not contain secret
      File.read(".env.example").should contain "\nSTORAGE_SECRET=\n"
      File.read(".gitignore").should eq "/lib/\n/storage/\n"
      File.read(".dockerignore").should eq "lib\nstorage\n"
      File.read("Dockerfile").should match(/^VOLUME \/data\nENV STORAGE_URL=disk:\/data\/storage\nUSER app$/m)
    end
  end

  it "loads the modules of --with and has the Dockerfile install their programs, also later" do
    azu = AZU.merge(%w[variants previews].to_h { |name| {"lib/azu/src/azu/storage/#{name}.cr", ""} })
    docker = "FROM build\nRUN apt-get update \\\n && apt-get install -y --no-install-recommends lld \\\n && true\nFROM run\nRUN apt-get update \\\n && apt-get install -y --no-install-recommends ca-certificates curl \\\n && true\nUSER app\n"
    in_tmp_project(files: azu.merge(schema).merge({"Dockerfile" => docker})) do
      run_command(AzuCLI::Commands::StorageInstall.new, ["--with", "variants"])[0].exit_code.should eq 0
      File.read("src/initializers/storage.cr").should contain %(require "azu/storage/cql"\nrequire "azu/storage/variants"\n)
      File.read("Dockerfile").should contain "ca-certificates curl libvips-tools \\\n"
      File.write("src/initializers/storage.cr", File.read("src/initializers/storage.cr") + "# mine\n")
      2.times { run_command(AzuCLI::Commands::StorageInstall.new, ["--with", "variants,previews"])[0].exit_code.should eq 0 }
      source = File.read("src/initializers/storage.cr")
      source.should contain "# mine"
      source.scan("azu/storage/variants").size.should eq 1
      source.scan("azu/storage/previews").size.should eq 1
      File.read("Dockerfile").should contain "ca-certificates curl libvips-tools poppler-utils ffmpeg \\\n"
      File.read("Dockerfile").should contain "recommends lld \\\n"
      Dir.glob("src/db/migrations/*").size.should eq 1

      run_command(AzuCLI::Commands::StorageInstall.new, ["--with", "analysis"])[0].error.to_s.should contain "no azu/storage/analysis"
      run_command(AzuCLI::Commands::StorageInstall.new, ["--with", "magic"])[0].exit_code.should eq 2
    end
  end

  it "uses the volume a Dockerfile has, and says what to do with one it does not know" do
    in_tmp_project(files: AZU.merge(schema).merge({"Dockerfile" => "FROM x\nVOLUME /data\nUSER app\n"})) do
      run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      File.read("Dockerfile").scan("VOLUME /data").size.should eq 1
      File.read("Dockerfile").should contain "ENV STORAGE_URL=disk:/data/storage"
    end
    in_tmp_project(files: AZU.merge(schema).merge({"Dockerfile" => "FROM x\n"})) do
      _, output = run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      File.read("Dockerfile").should eq "FROM x\n"
      output.should contain "to do  Give the container a volume"
    end
  end

  it "changes nothing the second time, and with --force adds no second migration" do
    in_tmp_project(files: AZU.merge(schema)) do
      run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      before = Dir.glob("**/*", match: :all).select { |path| File.file?(path) }.to_h { |path| {path, File.read(path)} }
      result, _ = run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      result.exit_code.should eq 1
      result, _ = run_command(AzuCLI::Commands::StorageInstall.new, ["--force"])
      result.exit_code.should eq 0
      before.each { |path, content| File.read(path).should eq content }
      Dir.glob("src/db/migrations/*").size.should eq 1
    end
  end

  it "refuses a project without a database, an azu without storage, and arguments" do
    in_tmp_project(files: AZU) do
      result, _ = run_command(AzuCLI::Commands::StorageInstall.new, [] of String)
      result.exit_code.should eq 1
      result.error.to_s.should contain "src/db/schema.cr"
    end
    in_tmp_project(files: schema) do
      run_command(AzuCLI::Commands::StorageInstall.new, [] of String)[0].error.to_s.should contain "shards update azu"
      run_command(AzuCLI::Commands::StorageInstall.new, ["x"])[0].exit_code.should eq 2
      Dir.exists?("src/initializers").should be_false
    end
  end
end
