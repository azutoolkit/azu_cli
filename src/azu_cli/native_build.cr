require "file_utils"
require "yaml"
require "./native_app"

module AzuCLI
  # Makes the files a person installs (`azu native:build`): the pages' assets, the server as one program that needs no
  # library the person may lack, and the window's bundle around both.
  class NativeBuild
    # What Tauri's bundler makes per system, the first ones by default. An AppImage is what an update on Linux
    # replaces; the bundler downloads tools for it, so it has to be asked for.
    BUNDLES  = {linux: %w[deb appimage rpm], darwin: %w[app dmg]}
    DEFAULTS = {linux: %w[deb], darwin: %w[app dmg]}
    SYSTEM   = {% if flag?(:darwin) %} :darwin {% else %} :linux {% end %}

    # The C and C++ runtime, and what WebKitGTK, which the window needs, is itself linked to.
    LINUX_RUNTIME = /\A(?:ld-linux[\w-]*|libc|libm|libdl|libpthread|librt|libresolv|libgcc_s|libstdc\+\+|libz|libxml2|libsqlite3)\.so/
    MACOS_SYSTEM  = %r{\A(?:/usr/lib/|/System/)}
    # Linked statically when the system has the .a file.
    STATIC = %w[gc pcre2-8 yaml ssl crypto sqlite3 xml2 icui18n icuuc icudata lzma z]
    # macOS brings these itself.
    MACOS_BRINGS = %w[sqlite3 xml2 icui18n icuuc icudata lzma z]
    # Of `public/`, what only development uses.
    LEFT_OUT = %w[hot]

    class Error < Exception
    end

    getter app : NativeApp
    getter bundles : Array(String)
    getter? release : Bool

    # *output*: where the tools' own output goes.
    def initialize(@app : NativeApp, @bundles : Array(String) = DEFAULTS[SYSTEM], @release : Bool = true, @output : IO = STDERR)
    end

    def self.bundles_error(bundles : Array(String)) : String?
      known = BUNDLES[SYSTEM]
      unknown = bundles - known
      return "--bundles needs at least one of: #{known.join(", ")}" if bundles.empty?
      "--bundles cannot be #{unknown.join(", ")} here. Choose from: #{known.join(", ")}" unless unknown.empty?
    end

    # The steps in order; each yields its name first. Returns the paths of the files made.
    def run(& : String ->) : Array(String)
      yield "Assets"
      build_assets
      yield "Server"
      server = build_server
      check_libraries(server)
      yield "Files"
      copy_files
      yield "Bundle"
      started = Time.utc
      bundle
      made(started)
    end

    # `public/build` for Vite, `public/assets/app.css` for a project without it.
    private def build_assets : Nil
      manifest = JSON.parse(File.read(File.join(app.root, "package.json")))
      script = {"build", "build:css"}.find { |name| manifest.dig?("scripts", name) }
      execute("npm", ["run", script], "The assets were not built") if script
    end

    private def build_server : String
      target = File.join(app.root, main_file)
      path = app.path("bin/#{app.server}-#{host}")
      Dir.mkdir_p(File.dirname(path))
      libraries = static_libraries
      args = ["build", target, "-o", path, "--link-flags", link_flags(libraries)]
      args.concat(release? ? ["--release", "--no-debug"] : ["--no-debug"])
      execute("crystal", args, "The server was not built", crystal_environment)
      File.chmod(path, 0o755)
      path
    ensure
      libraries.try { |folder| FileUtils.rm_rf(folder) }
    end

    # Crystal asks pkg-config which OpenSSL it builds for, and Homebrew's is not where pkg-config looks. Without an
    # answer it takes one before version 3, whose functions the linked library does not have.
    private def crystal_environment : Hash(String, String)
      prefix = SYSTEM == :darwin ? capture("brew", ["--prefix", "openssl@3"]) : nil
      NativeBuild.crystal_environment(prefix.try(&.strip), ENV["PKG_CONFIG_PATH"]?)
    end

    # :ditto:
    def self.crystal_environment(openssl : String?, paths : String?) : Hash(String, String)
      return {} of String => String unless openssl.presence
      {"PKG_CONFIG_PATH" => ["#{openssl}/lib/pkgconfig", paths.presence].compact.join(':')}
    end

    # A folder with only .a files, first in the linker's path: it takes the first library with the name it finds.
    private def static_libraries : String
      folder = app.path("bin/static")
      FileUtils.rm_rf(folder)
      Dir.mkdir_p(folder)
      wanted = SYSTEM == :darwin ? STATIC - MACOS_BRINGS : STATIC
      places = library_directories
      wanted.each do |name|
        archive = places.map { |place| File.join(place, "lib#{name}.a") }.find { |path| File.exists?(path) }
        File.symlink(archive, File.join(folder, "lib#{name}.a")) if archive
      end
      folder
    end

    private def link_flags(folder : String) : String
      flags = "-L#{Process.quote(File.expand_path(folder))}"
      return flags unless SYSTEM == :linux && File.exists?(File.join(folder, "libxml2.a"))
      # What libxml2 itself uses, which only its shared file names by itself. ICU is written in C++.
      extra = capture("pkg-config", ["--static", "--libs-only-l", "libxml-2.0"]) || return flags
      "#{flags} #{extra.strip}#{extra.includes?("icu") ? " -lstdc++ -lm" : nil}"
    end

    private def library_directories : Array(String)
      places = (capture("crystal", ["env", "CRYSTAL_LIBRARY_PATH"]) || "").strip.split(':', remove_empty: true)
      if SYSTEM == :darwin
        %w[openssl@3 bdw-gc pcre2 libyaml].each do |formula|
          capture("brew", ["--prefix", formula]).try { |prefix| places << File.join(prefix.strip, "lib") }
        end
      else
        capture("cc", ["-print-multiarch"]).try { |name| places << "/usr/lib/#{name.strip}" unless name.blank? }
        places.concat(["/usr/lib64", "/usr/lib", "/usr/local/lib"])
      end
      places.uniq
    end

    private def check_libraries(server : String) : Nil
      listing = SYSTEM == :darwin ? capture("otool", ["-L", server]) : capture("readelf", ["-d", server])
      raise Error.new("The server's libraries could not be read (#{SYSTEM == :darwin ? "otool" : "readelf"} is missing)") unless listing
      missing = NativeBuild.foreign_libraries(listing, SYSTEM)
      return if missing.empty?

      raise Error.new("The server needs libraries a person's computer may not have: #{missing.join(", ")}. " \
                      "Install their static versions (the .a files: on Debian and Ubuntu in the -dev packages, on macOS from Homebrew) and build again")
    end

    # The libraries in the listing of `readelf -d` or `otool -L` that a computer without Crystal may lack.
    def self.foreign_libraries(listing : String, system : Symbol) : Array(String)
      if system == :darwin
        listing.lines.skip(1).compact_map { |line| line[/^\s+(\S+) \(/, 1]? }.reject(&.matches?(MACOS_SYSTEM))
      else
        listing.scan(/\(NEEDED\).*\[([^\]]+)\]/).map(&.[1]).reject(&.matches?(LINUX_RUNTIME))
      end
    end

    # The app runs in the folder `app` of its resources, where it finds `public/` as in the project.
    private def copy_files : Nil
      folder = app.path("app")
      FileUtils.rm_rf(folder)
      Dir.mkdir_p(folder)
      public = File.join(app.root, "public")
      return unless Dir.exists?(public)
      FileUtils.cp_r(public, File.join(folder, "public"))
      LEFT_OUT.each { |name| File.delete?(File.join(folder, "public", name)) }
    end

    private def bundle : Nil
      app.lock_dependencies
      tauri = File.expand_path(File.join(app.root, "node_modules/.bin/tauri"))
      args = ["build", "--ci", "--bundles", bundles.join(','), "--config", NativeBuild.settings(app, version)]
      # Signing is Tauri's: it reads the keys from its own variables, which are passed on and never shown.
      execute(tauri, args, "The bundle was not made", NativeApp.cargo_environment)
    end

    # What a build adds to tauri.conf.json. It is not in the file because cargo refuses files that are not there yet,
    # as in `azu dev --native`. The version is the project's.
    def self.settings(app : NativeApp, version : String) : String
      {version: version, bundle: {externalBin: ["bin/#{app.server}"], resources: {"app" => "app"}}}.to_json
    end

    def version : String
      value = shard["version"]?.try(&.as_s?).to_s
      raise Error.new("shard.yml has no version like 1.2.3, which an installer needs") unless value.matches?(/\A\d+\.\d+\.\d+(?:[-+][\w.+-]+)?\z/)
      value
    end

    private def main_file : String
      shard["targets"]?.try(&.as_h?).try(&.values.first?).try(&.["main"]?).try(&.as_s?) || raise Error.new("shard.yml has no target to build")
    end

    private getter shard : YAML::Any do
      YAML.parse(File.read(File.join(app.root, "shard.yml")))
    end

    # The system's name as Rust writes it, which the bundler looks for behind the server's name.
    private getter host : String do
      (capture("rustc", ["-vV"]) || "")[/^host: (\S+)$/m, 1]? || raise Error.new("rustc does not say which system it builds for")
    end

    # The bundles written since *started*.
    private def made(started : Time) : Array(String)
      folder = File.join(app.target_directory, "release/bundle")
      Dir.glob(File.join(folder, "*", "*.{deb,rpm,AppImage,app,dmg,sig,tar.gz}")).select do |path|
        File.info(path).modification_time >= started - 2.seconds
      end.sort!
    end

    private def execute(command : String, args : Array(String), failure : String, env : Process::Env = nil) : Nil
      status = Process.run(command, args, env: env, chdir: app.root, output: @output, error: @output)
      raise Error.new("#{failure}: #{File.basename(command)} failed, and its output says why") unless status.success?
    rescue IO::Error
      raise Error.new("#{failure}: #{File.basename(command)} was not found")
    end

    private def capture(command : String, args : Array(String)) : String?
      text = IO::Memory.new
      status = Process.run(command, args, output: text, error: Process::Redirect::Close)
      text.to_s if status.success?
    rescue IO::Error
      nil
    end
  end
end
