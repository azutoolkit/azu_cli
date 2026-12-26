require "json"
require "./base"
require "../native_build"
require "../shard_file"

module AzuCLI
  module Commands
    # Makes the installer of a desktop app (`azu new --native`, `azu generate native`).
    class NativeBuildCommand < Base
      @bundles : Array(String) = NativeBuild::DEFAULTS[NativeBuild::SYSTEM]
      @release = true

      def initialize
        super("native:build", "Build the desktop app's installer for this system")
      end

      def native_json? : Bool
        true
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--bundles LIST", "What to make, separated by commas: #{NativeBuild::BUNDLES[:linux].join(", ")} on Linux [default: deb]; #{NativeBuild::BUNDLES[:darwin].join(", ")} on macOS [default: both]") do |list|
          @bundles = list.split(',').map(&.strip.downcase).reject(&.empty?).uniq!
        end
        parser.on("--fast", "Do not optimize the server: a quick build to try the installer with") { @release = false }
      end

      def execute : Result
        if early = preflight
          return early
        end
        return usage_error("native:build takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        if message = NativeBuild.bundles_error(@bundles)
          return usage_error(message)
        end
        app = NativeApp.new
        if problem = app.problem || project_problem
          return Result.error(problem)
        end

        warn_about(app)
        started = Time.instant
        files = NativeBuild.new(app, @bundles, @release).run { |step| Logger.info("#{step}...") }
        report(files, (Time.instant - started).total_seconds)
      rescue ex : NativeApp::Error | NativeBuild::Error
        Result.error(ex.message || "the installer was not made")
      end

      private def project_problem : String?
        unless ShardFile.dependency?("sqlite3")
          return "An installed app keeps its data in a SQLite file, and this project uses a database server. Use sqlite3 in shard.yml and src/db/schema.cr first"
        end
        "The bundler is not installed: npm install" unless File.exists?("node_modules/.bin/tauri")
      end

      private def warn_about(app : NativeApp) : Nil
        return unless app.identifier.starts_with?("com.example.")
        Logger.warn("The app's identifier is still #{app.identifier}. Choose your own in src-tauri/tauri.conf.json before people install it: their data is kept under it")
      end

      private def report(files : Array(String), seconds : Float64) : Result
        return Result.error("The bundler ended without an error, but made no file") if files.empty?
        if json?
          stdout.puts({v: 1, files: files.map { |path| {path: path, bytes: NativeBuildCommand.size(path)} }, seconds: seconds.round(1)}.to_json)
        else
          files.each { |path| stdout.puts "#{path} (#{NativeBuildCommand.size(path).humanize_bytes})" }
        end
        success
      end

      # Of a file, or of all files in an .app, which is a folder.
      def self.size(path : String) : Int64
        return File.size(path) if File.file?(path)
        Dir.glob(File.join(path, "**", "*")).sum(0_i64) { |file| File.file?(file) ? File.size(file) : 0_i64 }
      end

      protected def help_notes : String
        <<-HELP
          Builds the page's assets, the app as an optimized program and the window around it, for the system it runs on:
          a .deb needs Linux, an .app and a .dmg need macOS. Needs Rust, Node and, on Linux, WebKitGTK 4.1's development files.

          The app is linked so that it needs no library a person may lack; the build stops and names the ones it could not
          include. A program built on a new Linux does not start on an older one: build on the oldest you support.

          An installed app keeps its database and secrets in the person's data folder and brings the database up to date
          before it opens. The version is the one in shard.yml.

          An update on Linux replaces an AppImage (--bundles appimage), for which the bundler downloads its tools.
          Signing is Tauri's: set its variables (TAURI_SIGNING_PRIVATE_KEY, APPLE_SIGNING_IDENTITY, ...) for the command.
          This command never asks for a key, stores one or prints one.
          HELP
      end

      def examples : Array(String)
        ["azu native:build", "azu native:build --bundles deb,appimage", "azu native:build --fast --json"]
      end
    end
  end
end
