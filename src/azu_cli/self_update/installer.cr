require "compress/gzip"
require "digest/sha256"
require "file_utils"
require "yaml"
require "../ui"
require "./release"
require "./system"

module AzuCLI
  module SelfUpdate
    # Where the new version came from.
    enum Method
      Binary
      Source
    end

    # Puts a release of the CLI in the place of the installed one: the release's binary for this system, or a build of
    # its source when there is none. The installed binary is replaced by one rename, after the new one has run and
    # named its version, so whatever goes wrong before that leaves it as it was.
    class Installer
      # There is no binary that runs here: the source is the way.
      private class NoBinary < Exception
      end

      SOURCE_TOOLS = {"git", "crystal", "shards"}

      getter executable : String
      @staged : String?
      @workspace : String?

      def initialize(executable : String, @system : System, @ui : UI::Reporter, @asset : String? = Release::PLATFORM_ASSET)
        raise Error.new("The installed azu was not found at #{executable}") unless File.file?(executable)
        @executable = File.realpath(executable)
      end

      # Why this copy cannot be replaced, checked before anything is downloaded. `command` is how it was asked.
      def problem(command : String) : String?
        directory = File.dirname(@executable)
        if checkout = source_checkout
          return "#{@executable} belongs to a source checkout. Update it there: " \
                 "cd #{Process.quote(checkout)} && git pull && shards install && make build"
        end
        return if File::Info.writable?(directory)

        "#{directory} is not writable by you. Run: sudo #{Process.quote(@executable)} #{command}"
      end

      def install(version : String, from_source : Bool = false) : Method
        with_workspace do |workspace|
          method = from_source ? build(version, workspace) : fetch_or_build(version, workspace)
          @ui.task("Install", @executable) do
            File.rename(staged!, @executable)
            @staged = nil
          end
          refresh_manual(workspace)
          method
        end
      end

      # The checkout whose `bin/azu` this is (`make link`), if any.
      private def source_checkout : String?
        directory = File.dirname(@executable)
        root = File.dirname(directory)
        manifest = File.join(root, "shard.yml")
        return unless File.basename(directory) == "bin" && File.file?(manifest)
        root if YAML.parse(File.read(manifest))["name"]?.try(&.as_s?) == "azu_cli"
      rescue YAML::ParseException
        nil
      end

      private def fetch_or_build(version : String, workspace : String) : Method
        fetch(version, workspace)
        Method::Binary
      rescue ex : NoBinary
        @ui.note("#{ex.message}. Building it from source instead, which takes a few minutes.")
        build(version, workspace)
      end

      private def fetch(version : String, workspace : String) : Nil
        asset = @asset || raise NoBinary.new("Releases have no binary for this system")
        archive = File.join(workspace, asset)
        @ui.task("Download", asset) do |task|
          download(version, asset, archive, workspace)
        rescue ex : NoBinary
          task.skip("no binary")
          raise ex
        end
        @ui.task("Check", "version #{version}") do
          extract(archive, workspace)
          stage(File.join(workspace, "azu"), version)
        end
      end

      # SHA256SUMS lists the binaries a release has, so it is read first. A file that does not match it is never
      # installed, nor worked around with a build: something is wrong that a person should know about.
      private def download(version : String, asset : String, archive : String, workspace : String) : Nil
        sums = File.join(workspace, Release::CHECKSUMS)
        raise NoBinary.new("v#{version} has no binaries") unless Release.download(@system, version, Release::CHECKSUMS, sums)
        expected = Release.checksum(File.read(sums), asset) || raise NoBinary.new("v#{version} has no #{asset}")
        raise Error.new("v#{version} lists #{asset} but does not have it") unless Release.download(@system, version, asset, archive)
        return if Digest::SHA256.new.file(archive).hexfinal == expected
        raise Error.new("#{asset} does not match its checksum: nothing was installed. Try again; if it happens twice, " \
                        "report it at #{Release::REPOSITORY}/issues")
      end

      # Only the two files an update uses, by name.
      private def extract(archive : String, workspace : String) : Nil
        outcome = @system.run("tar", ["-xzf", archive, "-C", workspace, "azu", "azu.1"]) || raise Error.new("tar was not found")
        raise Error.new("Could not unpack the release: #{outcome.reason}") unless outcome.success?
      end

      private def build(version : String, workspace : String) : Method
        missing = SOURCE_TOOLS.reject { |tool| @system.installed?(tool) }
        unless missing.empty?
          raise Error.new("Building from source needs #{missing.join(", ")}. See https://azutoolkit.org/docs/cli/")
        end
        checkout = File.join(workspace, "source")
        @ui.task("Source", "v#{version}") do
          step("git", ["-c", "advice.detachedHead=false", "clone", "--quiet", "--depth", "1", "--branch", "v#{version}",
                       "#{Release::REPOSITORY}.git", checkout], workspace)
        end
        @ui.task("Shards", "shards install") { step("shards", ["install", "--production"], checkout) }
        @ui.task("Build", "shards build, a few minutes") { step("shards", ["build", "--production", "--no-debug"], checkout) }
        manual = File.join(checkout, "docs", "man", "azu.1")
        FileUtils.cp(manual, File.join(workspace, "azu.1")) if File.file?(manual)
        begin
          stage(File.join(checkout, "bin", "azu"), version)
        rescue ex : NoBinary
          raise Error.new(ex.message)
        end
        Method::Source
      end

      private def step(command : String, args : Array(String), directory : String) : Nil
        outcome = @system.run(command, args, chdir: directory, env: {"GIT_TERMINAL_PROMPT" => "0"})
        raise Error.new("Could not start #{command}") unless outcome
        raise Error.new("#{command} failed: #{outcome.reason}") unless outcome.success?
      end

      # Copies the new binary beside the installed one (a rename is atomic only within a file system) and asks it for
      # its version there, where it is going to run.
      private def stage(binary : String, version : String) : Nil
        raise Error.new("The release has no azu binary in it") unless File.info?(binary, follow_symlinks: false).try(&.file?)
        staged = File.join(File.dirname(@executable), ".azu-update-#{Random::Secure.hex(8)}")
        @staged = staged
        FileUtils.cp(binary, staged)
        File.chmod(staged, File.info(@executable).permissions.value | 0o500)

        # The workspace, so the project of the current directory has no say; plain, for `Azu CLI v<version>`
        outcome = @system.run(staged, ["version"], chdir: @workspace, env: {"AZU_UI" => "plain"})
        raise NoBinary.new("The azu of v#{version} does not start on this system") unless outcome && outcome.success?
        found = outcome.output[/^Azu CLI v(\S+)/m, 1]?
        raise Error.new("The release says it is #{found || "no version"}, not #{version}: nothing was installed") unless found == version
      rescue ex
        discard_staged # a refused candidate is not left beside the installed one
        raise ex
      end

      private def staged! : String
        @staged || raise Error.new("Nothing to install")
      end

      private def discard_staged : Nil
        @staged.try { |path| File.delete?(path) }
        @staged = nil
      end

      # The man page `make install` put beside the binary. Updated only where there is one, and never a reason to fail.
      private def refresh_manual(workspace : String) : Nil
        source = File.join(workspace, "azu.1")
        manual = File.expand_path("../share/man/man1/azu.1.gz", File.dirname(@executable))
        return unless File.file?(source) && File.file?(manual)

        fresh = "#{manual}.new"
        Compress::Gzip::Writer.open(fresh) { |gzip| File.open(source) { |page| IO.copy(page, gzip) } }
        File.rename(fresh, manual)
      rescue ex : IO::Error
        @ui.warn("The man page was not updated: #{ex.message}")
      end

      # A private temporary directory, removed with the staged binary when the block ends or the command is stopped.
      private def with_workspace(& : String -> T) : T forall T
        workspace = File.tempname("azu-update", "")
        @workspace = workspace
        Process.on_terminate do |reason|
          @system.stop
          clean(workspace)
          exit(reason.interrupted? ? 130 : 143)
        end
        Dir.mkdir(workspace, 0o700)
        yield workspace
      ensure
        workspace.try { |path| clean(path) }
        {Signal::INT, Signal::TERM, Signal::HUP}.each(&.reset)
      end

      private def clean(workspace : String) : Nil
        discard_staged
        FileUtils.rm_rf(workspace)
      end
    end
  end
end
