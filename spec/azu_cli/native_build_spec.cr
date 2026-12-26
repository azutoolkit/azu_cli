require "../spec_helper"
require "../support/command_helpers"

include CommandHelpers

private alias Build = AzuCLI::NativeBuild

private SHARD_YML = <<-YAML
  name: notes
  version: 1.4.0
  targets:
    notes:
      main: src/server.cr
  dependencies:
    sqlite3:
      github: crystal-lang/crystal-sqlite3
  YAML

private SETTINGS = {productName: "Notes", identifier: "com.example.notes", plugins: {azu: {server: "notes-server"}}}

private def tool(path : String, script : String) : Nil
  Dir.mkdir_p(File.dirname(path))
  File.write(path, "#!/bin/sh\n#{script}\n")
  File.chmod(path, 0o755)
end

# A project with a window, and programs of its own on PATH that write down how they were called.
private def in_native_project(libraries : String = "libc.so.6", shard_yml : String = SHARD_YML, &)
  in_tmp_project(shard_yml: shard_yml) do |dir|
    tools, calls = File.join(dir, "tools"), File.join(dir, "calls")
    Dir.mkdir_p("lib/azu/native/shell")
    File.write("lib/azu/native/shell/Cargo.lock", "# azu's\n")
    Dir.mkdir_p("src-tauri")
    File.write("src-tauri/tauri.conf.json", SETTINGS.to_json)
    File.write("src-tauri/Cargo.toml", "[package]\nname = \"notes-desktop\"\nversion = \"0.1.0\"\n\n[dependencies]\n")
    File.write("package.json", %({"scripts": {"build": "vite build"}}))
    Dir.mkdir_p("public/build")
    File.write("public/build/app.js", "1")
    File.write("public/hot", "http://localhost:5173")
    tool("#{tools}/npm", %(echo "npm $*" >> #{calls}))
    tool("#{tools}/cargo", "exit 0")
    tool("#{tools}/rustc", "echo 'host: x86_64-unknown-linux-gnu'")
    tool("#{tools}/crystal", <<-SH)
      if [ "$1" = env ]; then echo #{dir}/none; exit; fi
      echo "crystal $*" >> #{calls}
      while [ $# -gt 0 ]; do [ "$1" = -o ] && touch "$2"; shift; done
      SH
    listing = libraries.split.map { |name| " 0x01 (NEEDED)  Shared library: [#{name}]" }.join('\n')
    tool("#{tools}/readelf", "echo '#{listing}'")
    tool("#{dir}/node_modules/.bin/tauri", <<-SH)
      echo "tauri $*" >> #{calls}
      mkdir -p src-tauri/target/release/bundle/deb && echo made > src-tauri/target/release/bundle/deb/Notes_1.4.0_amd64.deb
      SH
    path, target = ENV["PATH"], ENV.delete("CARGO_TARGET_DIR")
    begin
      ENV["PATH"] = "#{tools}:#{path}"
      yield dir, calls
    ensure
      ENV["PATH"] = path
      ENV["CARGO_TARGET_DIR"] = target
    end
  end
end

describe Build do
  it "tells pkg-config where Homebrew keeps OpenSSL, before the paths it was given" do
    Build.crystal_environment("/opt/homebrew/opt/openssl@3", "/opt/more").should eq({"PKG_CONFIG_PATH" => "/opt/homebrew/opt/openssl@3/lib/pkgconfig:/opt/more"})
    Build.crystal_environment("/opt/homebrew/opt/openssl@3", nil).should eq({"PKG_CONFIG_PATH" => "/opt/homebrew/opt/openssl@3/lib/pkgconfig"})
    Build.crystal_environment(nil, "/opt/more").should be_empty
  end

  it "names the libraries a person may lack" do
    linux = <<-TEXT
       0x0000000000000001 (NEEDED)             Shared library: [libssl.so.3]
       0x0000000000000001 (NEEDED)             Shared library: [libstdc++.so.6]
       0x0000000000000001 (NEEDED)             Shared library: [libxml2.so.2]
       0x0000000000000001 (NEEDED)             Shared library: [libcrypto.so.3]
       0x0000000000000001 (NEEDED)             Shared library: [ld-linux-x86-64.so.2]
       0x000000000000001d (RUNPATH)            Library runpath: [/opt]
      TEXT
    Build.foreign_libraries(linux, :linux).should eq ["libssl.so.3", "libcrypto.so.3"]

    macos = "bin/notes:\n\t/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib (compatibility version 3.0.0)\n\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n"
    Build.foreign_libraries(macos, :darwin).should eq ["/opt/homebrew/opt/openssl@3/lib/libssl.3.dylib"]
  end

  {% if flag?(:linux) %}
    it "builds the assets, the server and the bundle, with the project's version" do
      in_native_project do |dir, calls|
        result, output = run_command(AzuCLI::Commands::NativeBuildCommand.new, ["--json"])

        result.success?.should be_true
        document = JSON.parse(output)
        document["files"][0]["path"].as_s.should end_with "Notes_1.4.0_amd64.deb"
        npm, crystal, tauri = File.read_lines(calls)
        npm.should eq "npm run build"
        crystal.should contain "build ./src/server.cr -o ./src-tauri/bin/notes-server-x86_64-unknown-linux-gnu"
        crystal.should contain "--release"
        tauri.should contain "--bundles deb"
        settings = JSON.parse(tauri[/--config ({.*\})/, 1])
        settings["version"].should eq "1.4.0"
        settings.dig("bundle", "externalBin", 0).should eq "bin/notes-server"
        File.read("src-tauri/app/public/build/app.js").should eq "1"
        File.exists?("src-tauri/app/public/hot").should be_false # the address of a dev server no person has
        File.read("src-tauri/Cargo.lock").should eq "# azu's\n"
      end
    end

    it "stops before the bundle when a library cannot be included" do
      in_native_project(libraries: "libc.so.6 libssl.so.3") do |_, calls|
        result, _ = run_command(AzuCLI::Commands::NativeBuildCommand.new, ["--fast"])
        result.exit_code.should eq 1
        result.error.should contain "libssl.so.3"
        File.read(calls).should_not contain "tauri build"
        File.read(calls).should_not contain "--release"
      end
    end

    it "refuses bundles of another system, and arguments, with exit code 2" do
      in_native_project do |_, calls|
        [["--bundles", "dmg"], ["--bundles", ","], ["now"], ["--sign"]].each do |args|
          run_command(AzuCLI::Commands::NativeBuildCommand.new, args)[0].exit_code.should eq 2
        end
        File.exists?(calls).should be_false
      end
    end
  {% end %}

  it "says what is missing before it builds" do
    in_native_project do |_, calls|
      File.delete("node_modules/.bin/tauri")
      run_command(AzuCLI::Commands::NativeBuildCommand.new, [] of String)[0].error.should contain "npm install"
      File.write("shard.yml", SHARD_YML.gsub("sqlite3", "pg"))
      run_command(AzuCLI::Commands::NativeBuildCommand.new, [] of String)[0].error.should contain "SQLite"
      FileUtils.rm_rf("src-tauri")
      run_command(AzuCLI::Commands::NativeBuildCommand.new, [] of String)[0].error.should contain "azu generate native"
      File.exists?(calls).should be_false
    end
  end
end

describe AzuCLI::NativeApp do
  it "takes an app without a database, and not one with a database server" do
    in_native_project do
      AzuCLI::NativeApp.database_server?.should be_false
      File.write("shard.yml", SHARD_YML.gsub("sqlite3", "pg"))
      AzuCLI::NativeApp.database_server?.should be_true
      File.write("shard.yml", "name: notes\nversion: 0.1.0\ndependencies:\n  azu:\n    github: azutoolkit/azu\n")
      AzuCLI::NativeApp.database_server?.should be_false
    end
  end

  it "develops as an app of its own, so an installed one keeps its data" do
    in_native_project do
      settings = JSON.parse(AzuCLI::NativeApp.new.development_settings)
      settings["identifier"].should eq "com.example.notes.dev"
    end
  end

  it "does not give cargo a linker flag meant for Crystal" do
    compiler = ENV["CC"]?
    ENV["CC"] = "cc -fuse-ld=lld"
    AzuCLI::NativeApp.cargo_environment.should eq({"CC" => "cc"})
    ENV["CC"] = "clang"
    AzuCLI::NativeApp.cargo_environment.should be_empty
  ensure
    ENV["CC"] = compiler
  end

  it "refuses a server name that is a path" do
    in_native_project do
      File.write("src-tauri/tauri.conf.json", {plugins: {azu: {server: "../x"}}}.to_json)
      expect_raises(AzuCLI::NativeApp::Error, "file name") { AzuCLI::NativeApp.new.server }
    end
  end
end
