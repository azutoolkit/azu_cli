require "../../spec_helper"

private DOCUMENT = %({"paths": {
  "/posts": {"get": {"operationId": "Blog.Posts.IndexEndpoint", "responses": {"200": {"content": {"application/json": {"schema": {}}}}}}},
  "/posts/{id}": {"delete": {"operationId": "Blog.Posts.DestroyEndpoint", "responses": {"204": {}},
    "parameters": [{"name": "id", "in": "path", "required": true, "schema": {"type": "integer"}}]}}}})

private CLIENT = "frontend/api/client.ts"

private def with_blog(&)
  root = File.tempname("azu-client")
  Dir.mkdir_p(File.join(root, "blog", "src"))
  File.write(File.join(root, "blog", "shard.yml"), "name: blog\nversion: 0.1.0\n")
  File.write(File.join(root, "blog", "src", "blog.cr"), "")
  state = ENV["XDG_STATE_HOME"]?
  ENV["XDG_STATE_HOME"] = File.join(root, "state")
  Dir.cd(File.join(root, "blog")) { yield }
ensure
  state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
  FileUtils.rm_rf(root) if root
end

private def generate(*args : String, document : String = DOCUMENT) : {AzuCLI::Commands::Result, String}
  original = AzuCLI::Commands::OpenAPI::Export.loader
  AzuCLI::Commands::OpenAPI::Export.loader = ->(_file : String, _title : String, _version : String) : String { document }
  command = AzuCLI::Commands::Generate.new
  command.stdout = output = IO::Memory.new
  command.parse_args(["client", *args])
  result = command.preflight || command.execute
  {result, output.to_s}
ensure
  AzuCLI::Commands::OpenAPI::Export.loader = original.not_nil!
end

describe "azu generate client" do
  it "writes the client, says what it could not type, and is undone by azu undo" do
    with_blog do
      result, output = generate("--yes")

      result.success?.should be_true
      File.read(CLIENT).should contain("export class BlogClient {")
      output.should contain("1 of 2 methods return unknown")
      output.should contain("posts.index (GET /posts)")

      undo = AzuCLI::Commands::Undo.new
      undo.stdout = IO::Memory.new
      undo.parse_args([] of String)
      undo.execute.success?.should be_true
      File.exists?(CLIENT).should be_false
    end
  end

  it "writes nothing with --dry-run, and answers one document with --json" do
    with_blog do
      result, output = generate("--dry-run", "--json")

      result.success?.should be_true
      document = JSON.parse(output)
      document["files"][0]["path"].should eq(CLIENT)
      document["notes"].size.should eq(1)
      File.exists?(CLIENT).should be_false
    end
  end

  it "writes to --output, also below a folder the preview's copy of a project leaves out" do
    with_blog do
      generate("--output", "web/lib/api.ts", "--yes").first.success?.should be_true
      File.exists?("web/lib/api.ts").should be_true
    end
  end

  it "overwrites its own file, and not one it did not write" do
    with_blog do
      generate("--yes")
      File.write(CLIENT, "#{File.read(CLIENT)}// edited\n")
      generate("--yes").first.success?.should be_true
      File.read(CLIENT).should_not contain("// edited")

      File.write(CLIENT, "export const mine = 1;\n")
      result, _ = generate("--yes")
      result.exit_code.should eq(2)
      File.read(CLIENT).should eq("export const mine = 1;\n")

      generate("--yes", "--force").first.success?.should be_true
      File.read(CLIENT).should contain("BlogClient")
    end
  end

  it "compares with --check, and writes nothing" do
    with_blog do
      generate("--check").first.exit_code.should eq(1)
      File.exists?(CLIENT).should be_false

      generate("--yes")
      generate("--check").first.success?.should be_true
      File.write(CLIENT, "#{File.read(CLIENT)}\n")
      result, output = generate("--check", "--json")
      result.exit_code.should eq(1)
      JSON.parse(output)["up_to_date"].should be_false
    end
  end

  it "refuses a path outside the project, another kind of file, a symlink and a name" do
    with_blog do
      File.symlink("/dev/null", "link.ts")
      [["--output", "../client.ts"], ["--output", "a/../../client.ts"], ["--output", "/tmp/client.ts"], ["--output", "src/blog.cr"], ["--output", "link.ts"], ["Posts"]].each do |args|
        generate(*{args.first, args[1]? || "--yes"}).first.exit_code.should eq(2)
      end
      Dir.glob("**/*.ts").should eq(["link.ts"])
    end
  end

  it "fails for an app without endpoints, and outside a project" do
    with_blog do
      generate("--yes", document: %({"paths": {}})).first.exit_code.should eq(1)
      File.delete("src/blog.cr")
      generate("--yes").first.exit_code.should eq(1)
      File.exists?(CLIENT).should be_false
    end
  end

  it "keeps --output to itself" do
    with_blog do
      command = AzuCLI::Commands::Generate.new
      command.stdout = IO::Memory.new
      command.parse_args(["policy", "Post", "--output", "x.ts"])
      (command.preflight || command.execute).exit_code.should eq(2)
      Dir.exists?("src/policies").should be_false
    end
  end
end
