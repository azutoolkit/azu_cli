require "json"
require "file_utils"

module AzuCLI
  # The desktop side of a project (`azu generate native`): where the window's crate is, and building it. Used by
  # `azu dev --native`, `azu native:build` and `azu doctor`.
  class NativeApp
    DIRECTORY = "src-tauri"
    SHELL     = "lib/azu/native/shell"
    MISSING   = "This project has no desktop window: azu generate native adds one"

    class Error < Exception
    end

    getter root : String

    def initialize(@root : String = ".")
    end

    def self.present?(root : String = ".") : Bool
      File.exists?(File.join(root, DIRECTORY, "tauri.conf.json"))
    end

    # Whether the app needs a database server, which a person's computer does not have. An app without a database is fine.
    def self.database_server?(root : String = ".") : Bool
      shard = File.join(root, ShardFile::PATH)
      !ShardFile.dependency?("sqlite3", shard) && {"pg", "mysql"}.any? { |driver| ShardFile.dependency?(driver, shard) }
    end

    getter settings : JSON::Any do
      JSON.parse(File.read(path("tauri.conf.json")))
    rescue ex : JSON::ParseException
      raise Error.new("#{DIRECTORY}/tauri.conf.json is not valid JSON: #{ex.message}")
    end

    # The server's file name beside the window's program (`plugins.azu.server`).
    def server : String
      name = settings.dig?("plugins", "azu", "server").try(&.as_s?)
      raise Error.new("#{DIRECTORY}/tauri.conf.json names no server in plugins.azu.server") unless name
      raise Error.new("plugins.azu.server is a file name, not #{name.inspect}") unless name.matches?(/\A[\w.-]+\z/)
      name
    end

    def identifier : String
      settings["identifier"]?.try(&.as_s?).to_s
    end

    # The name in Cargo.toml's [package], which is the name of the program a build makes.
    def crate : String
      File.read(path("Cargo.toml"))[/^\[package\][^\[]*?^name\s*=\s*"([\w-]+)"/m, 1]? ||
        raise Error.new("#{DIRECTORY}/Cargo.toml has no package name")
    end

    # The window `azu dev --native` runs. It takes the server from AZU_NATIVE_PROGRAM.
    def debug_program : String
      File.join(File.expand_path(target_directory), "debug", crate)
    end

    def target_directory : String
      ENV["CARGO_TARGET_DIR"]?.presence || path("target")
    end

    # `cargo` resolves what a project without a Cargo.lock uses to the newest release. The shell's own lock file has
    # the versions azu was tested with: the first build starts from it, and the project keeps its Cargo.lock.
    def lock_dependencies : Nil
      shell = File.join(root, SHELL, "Cargo.lock")
      lock = path("Cargo.lock")
      File.copy(shell, lock) if File.exists?(shell) && !File.exists?(lock)
    end

    # What `azu dev --native` builds with: an app of its own to the system, so that it neither shares a data folder with
    # the installed one nor is taken for a second start of it.
    def development_settings : String
      {productName: "#{settings["productName"]?} (dev)", identifier: "#{identifier}.dev"}.to_json
    end

    # The environment for cargo. `CC="cc -fuse-ld=lld"`, which a Crystal build may need, is not for its C sources.
    def self.cargo_environment : Hash(String, String)
      compiler = ENV["CC"]?.presence
      return {} of String => String unless compiler && compiler.includes?("-fuse-ld=")
      {"CC" => compiler.split.reject(&.starts_with?("-fuse-ld=")).join(' ')}
    end

    # Why the window cannot be built here, if it cannot.
    def problem : String?
      return MISSING unless NativeApp.present?(root)
      return "This project's azu has no native windows (#{SHELL} is missing): run shards install" unless Dir.exists?(File.join(root, SHELL))
      "Rust is not installed: the window is a Rust program (https://rustup.rs)" unless Process.find_executable("cargo")
    end

    def path(name : String) : String
      File.join(root, DIRECTORY, name)
    end
  end
end
