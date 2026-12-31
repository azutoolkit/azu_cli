require "../../spec_helper"
require "../../support/generator_helpers"

include GeneratorHelpers

private alias Native = AzuCLI::Generate::Native

private WIRED = %w[src/my-notes.cr src/server.cr vite.config.js package.json shard.yml .gitignore]

# What `azu new` writes, so a change of a template that the wiring looks for fails here.
private def in_new_project(frontend : String = "inertia-react", database : String = "sqlite", &)
  in_generated_project do
    project = AzuCLI::Generate::Project.new(project: "my-notes", module_name: "MyNotes", author: "A", email: "a@example.com",
      license: "MIT", project_type: "web", database: database, test_framework: "spec", ci_setup: "None", docker_support: false,
      git_init: false, include_example: true, include_joobq: false, env: "development", frontend: frontend)
    project.render(".", force: true, interactive: false, list: false, color: false)
    project.render_frontend(".")
    yield
  end
end

private def native
  Native.new("MyNotes")
end

describe Native do
  it "writes the window's crate, the menu and the migrations" do
    in_new_project do
      wiring = native.render(".")

      settings = JSON.parse(File.read("src-tauri/tauri.conf.json"))
      settings["productName"].should eq "My Notes"
      settings["identifier"].should eq "com.example.my-notes"
      settings["mainBinaryName"].should eq "my_notes"
      settings.dig("plugins", "azu", "server").should eq "my_notes-server"
      settings["bundle"]["icon"].as_a.each { |icon| File.exists?(File.join("src-tauri", icon.as_s)).should be_true }
      File.read("src-tauri/Cargo.toml").should contain %(azu-shell = { path = "../lib/azu/native/shell" })
      File.read("src/initializers/native.cr").should contain ":copy, :paste"
      migrations = File.read("src/db/native_migrations.cr")
      migrations.should contain "module MyNotes::NativeMigrations"
      migrations.should contain "MyNotesDB.migrator"
      File.exists?("src/db/migrations/.gitkeep").should be_true
      wiring.advice.should be_empty
      (WIRED - wiring.changed).should eq ["shard.yml"] # a new project asks for a newer azu already
    end
  end

  it "keeps the icons as the images they are" do
    in_new_project do
      native.render(".")
      File.open("src-tauri/icons/128x128.png", &.read_at(0, 8, &.gets_to_end)).to_slice.should eq Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
      File.read("src-tauri/icons/icon.icns").should start_with "icns"
    end
  end

  it "boots before the .env files and azu are loaded, and migrates before the server starts" do
    in_new_project do
      native.render(".")
      app = File.read("src/my-notes.cr")
      order = [%(require "azu/env"), %(require "azu/native/boot"), "Azu::Native.boot(secrets: [", "\nAzu::Env.load_all", %(require "azu"\n)].map { |text| app.index!(text) }
      order.should eq order.sort
      Native::SECRETS.each { |name| app.should contain name.inspect }

      server = File.read("src/server.cr")
      server.should contain %(require "./my-notes"\nrequire "./db/native_migrations"\n)
      server.should contain "MyNotes::NativeMigrations.run\nMyNotes.start MyNotes.handlers"
    end
  end

  it "lets the window use Vite's dev server, pins the bundler and asks for the azu that has windows" do
    in_new_project do
      File.write("shard.yml", File.read("shard.yml").sub(AzuCLI::Generate::Project::AZU_VERSION, ">= 1.25.0, < 2.0")) # as an older project has it
      native.render(".")
      File.read("vite.config.js").should contain %(server: { cors: { origin: [defaultAllowedOrigins, "app://localhost"] }, watch: { ignored } })
      JSON.parse(File.read("package.json")).dig("devDependencies", "@tauri-apps/cli").should eq Native::TAURI_CLI
      YAML.parse(File.read("shard.yml")).dig("dependencies", "azu", "version").should eq Native::AZU_VERSION
      File.read(".gitignore").should contain "/src-tauri/target/"
    end
  end

  it "never lowers the azu a project asks for" do
    in_new_project do
      native.render(".")
      YAML.parse(File.read("shard.yml")).dig("dependencies", "azu", "version").should eq AzuCLI::Generate::Project::AZU_VERSION
    end
  end

  it "wires once" do
    in_new_project do
      native.render(".")
      before = WIRED.map { |path| File.read(path) }
      again = native.render(".", force: true)
      again.changed.should be_empty
      again.advice.should be_empty
      WIRED.map { |path| File.read(path) }.should eq before
      expect_raises(ArgumentError, "--force") { native.render(".") }
    end
  end

  it "works without Vite" do
    in_new_project(frontend: "tailwind") do
      wiring = native.render(".")
      wiring.advice.should be_empty
      File.exists?("vite.config.js").should be_false
      JSON.parse(File.read("package.json")).dig("devDependencies", "@tauri-apps/cli").should eq Native::TAURI_CLI
    end
  end

  it "adds a server setting to the vite.config.js of an older project" do
    in_new_project do
      File.write("vite.config.js", File.read("vite.config.js").sub("  server: { watch: { ignored } },\n", ""))
      native.render(".").advice.should be_empty
      File.read("vite.config.js").should contain %(  publicDir: false,\n  server: { cors: { origin: [defaultAllowedOrigins, "app://localhost"] } },\n)
    end
  end

  it "leaves server settings of the project's own alone" do
    in_new_project do
      own = File.read("vite.config.js").sub("  server: { watch: { ignored } },", "  server: {\n    port: 3001,\n  },")
      File.write("vite.config.js", own)
      native.render(".").advice.join.should contain "app://localhost"
      File.read("vite.config.js").should eq own
    end
  end

  it "leaves files it does not know alone and says what to add" do
    in_new_project do
      File.write("src/server.cr", "puts 1\n")
      File.write("vite.config.js", "export default {}\n")
      File.write("package.json", %({"private": true}\n))
      File.write("shard.yml", File.read("shard.yml").sub(/version: ">= 1\.\d+\.\d+, < 2\.0"/, "branch: master"))
      advice = native.render(".").advice.join("\n")

      File.read("src/server.cr").should eq "puts 1\n"
      File.read("vite.config.js").should eq "export default {}\n"
      File.read("package.json").should eq %({"private": true}\n)
      ["MyNotes::NativeMigrations.run", "app://localhost", "@tauri-apps/cli@", "require azu `#{Native::AZU_VERSION}`"].each { |text| advice.should contain text }
    end
  end

  it "keeps a newer azu requirement" do
    in_new_project do
      newer = File.read("shard.yml").sub(/>= 1\.\d+\.\d+, < 2\.0/, ">= 1.40.2, < 2.0")
      File.write("shard.yml", newer)
      native.render(".").advice.should be_empty
      File.read("shard.yml").should eq newer
    end
  end
end
