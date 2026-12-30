require "../spec_helper"
require "file_utils"

private def project(files : Hash(String, String), &)
  root = File.join(Dir.tempdir, "azu-context-#{Random::Secure.hex(8)}")
  begin
    files.each do |name, content|
      FileUtils.mkdir_p(File.dirname(File.join(root, name)))
      File.write(File.join(root, name), content)
    end
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

private BLOG = {
  "shard.yml"                                        => "name: blog\nversion: 0.1.0\ndependencies:\n  azu:\n    github: azutoolkit/azu\n  cql:\n    github: azutoolkit/cql\n  sqlite3:\n    github: crystal-lang/crystal-sqlite3\n",
  "shard.lock"                                       => "version: 2.0\nshards:\n  azu:\n    git: https://github.com/azutoolkit/azu.git\n    version: 1.5.5\n  cql:\n    git: https://github.com/azutoolkit/cql.git\n    version: 1.1\n  radix:\n    git: https://example.test/radix.git\n    version: 0.4.1\n",
  "src/blog.cr"                                      => "require \"azu\"\n\nmodule Journal\nend\n",
  "public/templates/layout.jinja"                    => "",
  "src/db/schema.cr"                                 => "JournalDB = Azu::CQL.schema :journal_db do\nend\n",
  "src/db/migrations/20261023111721_create_posts.cr" => "class CreatePosts < CQL::Migration(20261023111721)\nend\n",
  "src/db/migrations/notes.cr"                       => "# not a migration\n",
  "src/models/post.cr"                               => "require \"cql\"\n\nclass Post\n  include CQL::ActiveRecord::Model(Int64)\n  db_context JournalDB, :posts\nend\n",
  "src/models/concerns/sluggable.cr"                 => "module Sluggable\nend\n",
  "src/endpoints/posts/create_endpoint.cr"           => "module Journal\n  struct Posts::CreateEndpoint\n    include Azu::Endpoint(Posts::CreateRequest, Azu::Response::Empty)\n\n    post \"/posts\"\n\n    def call : Azu::Response::Empty\n      redirect to: \"/posts\", status: 303\n    end\n  end\nend\n",
  "src/endpoints/posts/index_endpoint.cr"            => "module Journal\n  struct Posts::IndexEndpoint\n    include Azu::Endpoint(Posts::IndexRequest, Posts::IndexPage)\n\n    get \"/posts\"\n    get \"/\"\n  end\nend\n",
  "src/jobs/digest_job.cr"                           => "module Journal\n  struct DigestJob\n    include JoobQ::Job\n  end\nend\n",
  "src/channels/chat_channel.cr"                     => "module Journal\n  class ChatChannel < Azu::Channel\n    ws \"/chat\"\n  end\nend\n",
  ".env.example"                                     => "PORT=4000\n# DATABASE_URL=\nCSRF_SECRET=\nSESSION_SECRET=\n",
  ".env"                                             => "CSRF_SECRET=0123456789abcdef-not-to-be-printed\nSESSION_SECRET=\n",
  "AGENTS.md"                                        => "# Agents\n",
}

describe AzuCLI::ProjectContext do
  it "reads the project, its locked versions and its database from the files" do
    project(BLOG) do |root|
      context = AzuCLI::ProjectContext.new(root, ->(_name : String) { nil.as(String?) })

      context.project?.should be_true
      context.name.should eq("blog")
      context.module_name.should eq("Journal")
      context.kind.should eq("web")
      context.locked.should eq({"azu" => "1.5.5", "cql" => "1.1"})
      context.database_adapter.should eq("sqlite")
      context.schema_name.should eq("JournalDB")
      context.migrations.map { |migration| {migration.version, migration.name} }.should eq([{"20261023111721", "create_posts"}])
    end
  end

  it "lists models, the routes as written, jobs and channels under the app's module" do
    project(BLOG) do |root|
      context = AzuCLI::ProjectContext.new(root, ->(_name : String) { nil.as(String?) })

      context.models.map { |model| {model.name, model.table, model.file} }.should eq([{"Post", "posts", "src/models/post.cr"}])
      context.routes.map { |route| {route.method, route.path, route.endpoint, route.request, route.response} }.should eq([
        {"POST", "/posts", "Journal::Posts::CreateEndpoint", "Posts::CreateRequest", "Azu::Response::Empty"},
        {"GET", "/posts", "Journal::Posts::IndexEndpoint", "Posts::IndexRequest", "Posts::IndexPage"},
        {"GET", "/", "Journal::Posts::IndexEndpoint", "Posts::IndexRequest", "Posts::IndexPage"},
      ])
      context.jobs.should eq(["Journal::DigestJob"])
      context.channels.should eq(["Journal::ChatChannel"])
      context.agent_files.should eq(["AGENTS.md"])
    end
  end

  it "lists what the app declares with Azu.infrastructure, and whether it is set" do
    project(BLOG.merge({"src/initializers/infrastructure.cr" => %(Azu.infrastructure do\n  database :main, url: "DATABASE_URL", engine: :sqlite\n  secret "STRIPE_KEY"\nend\n)})) do |root|
      context = AzuCLI::ProjectContext.new(root, ->(name : String) { name == "STRIPE_KEY" ? "hunter2" : nil })
      context.infrastructure.map { |one| {one.kind, one.name, one.variable, one.engine, one.set} }.should eq([
        {"database", "main", "DATABASE_URL", "sqlite", false}, {"secret", "STRIPE_KEY", "STRIPE_KEY", nil, true},
      ])
      JSON.parse(context.to_json)["infrastructure"][0]["variable"].should eq "DATABASE_URL"
      (context.to_json + context.to_text).should_not contain "hunter2"
    end
  end

  it "says which variables are set, and never a value" do
    project(BLOG) do |root|
      context = AzuCLI::ProjectContext.new(root, ->(name : String) { name == "DATABASE_URL" ? "postgres://u:hunter2@db/blog" : nil })

      context.variables.map { |variable| {variable.name, variable.set} }.should eq([
        {"PORT", false}, {"DATABASE_URL", true}, {"CSRF_SECRET", true}, {"SESSION_SECRET", false},
      ])
      document = context.to_json
      document.should_not contain("hunter2")
      document.should_not contain("not-to-be-printed")
      context.to_text.should_not contain("hunter2")
      JSON.parse(document)["v"].as_i.should eq(1)
    end
  end

  it "calls a project without azu a cli, and one without templates an api" do
    project({"shard.yml" => "name: tool\ndependencies:\n  cadmium:\n    github: x/y\n"}) do |root|
      AzuCLI::ProjectContext.new(root).kind.should eq("cli")
    end
    project({"shard.yml" => "name: api\ndependencies:\n  azu:\n    github: azutoolkit/azu\n"}) do |root|
      AzuCLI::ProjectContext.new(root).kind.should eq("api")
    end
  end

  it "is not a project without a shard.yml, and survives a broken one" do
    project({"README.md" => ""}) { |root| AzuCLI::ProjectContext.new(root).project?.should be_false }
    project({"shard.yml" => "name: [unclosed\n", "shard.lock" => ": : :\n"}) do |root|
      context = AzuCLI::ProjectContext.new(root)
      context.locked.should be_empty
      context.dependencies.should be_empty
      JSON.parse(context.to_json)["routes"].as_a.should be_empty
    end
  end
end

describe AzuCLI::Commands::Context do
  it "prints the snapshot as JSON with --json, and refuses to run outside a project" do
    project(BLOG) do |root|
      Dir.cd(root) do
        command = AzuCLI::Commands::Context.new
        command.stdout = IO::Memory.new
        command.parse_args(["--json"])
        command.preflight.should be_nil
        command.execute.success?.should be_true
        JSON.parse(command.stdout.to_s)["project"]["module"].as_s.should eq("Journal")
      end
    end
    project({"README.md" => ""}) do |root|
      Dir.cd(root) do
        result = AzuCLI::Commands::Context.new.tap(&.parse_args([] of String)).execute
        result.exit_code.should eq(1)
      end
    end
  end
end
