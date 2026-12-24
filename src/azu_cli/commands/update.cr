require "./base"
require "../self_update/installer"

module AzuCLI
  module Commands
    # Replaces the installed CLI with a newer release.
    class Update < Base
      # The programs an update runs, the binary it replaces and the archive it looks for; set in specs.
      property system : SelfUpdate::System = SelfUpdate::LocalSystem.new
      property executable : String = Process.executable_path || "azu"
      property asset : String? = SelfUpdate::Release::PLATFORM_ASSET

      @check = false
      @source = false
      @force = false
      @requested : String?

      def initialize
        super("update", "Update the Azu CLI to its latest release")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--check", "Say whether a newer release exists, and change nothing") { @check = true }
        parser.on("--version VERSION", "Install this release, newer or older (0.1.90)") do |text|
          @requested = SelfUpdate::Release.parse_version(text) || raise ArgumentError.new("Not a release version: #{text}")
        end
        parser.on("--source", "Build the release from source, even if it has a binary for this system") { @source = true }
        parser.on("--force", "Install the release again when it is the installed one") { @force = true }
      end

      def native_json? : Bool
        true
      end

      def execute : Result
        return usage_error("azu update takes no arguments (got #{positional.join(" ")})") unless positional.empty?

        latest = SelfUpdate::Release.latest(system) unless @requested
        target = @requested || latest || VERSION
        return answer(target, latest) if @check || !install?(target)

        installer = SelfUpdate::Installer.new(executable, system, reporter, asset)
        if problem = installer.problem(Process.quote(["update"] + get_args))
          return Result.error(problem)
        end
        method = SelfUpdate::Method::Binary
        reporter.group("Update azu") { method = installer.install(target, from_source: @source) }
        report(target, latest, method, installer.executable)
      rescue ex : SelfUpdate::Error | IO::Error
        Result.error(ex.message || "The update failed")
      end

      # The latest release replaces an older one only (a build of master can be ahead of it); a release named with
      # --version replaces any other.
      private def install?(target : String) : Bool
        return true if @force || @source && target == VERSION
        @requested ? target != VERSION : SelfUpdate::Release.newer?(target, VERSION)
      end

      # Nothing was installed: --check, or there is nothing to do.
      private def answer(target : String, latest : String?) : Result
        available = SelfUpdate::Release.newer?(target, VERSION)
        return document(target, latest, available) if json?

        if available
          ui.note("azu #{target} is available (you have #{VERSION}). Run: azu update#{" --version #{target}" if @requested}")
        elsif target == VERSION
          ui.note(@requested ? "azu #{VERSION} is already installed" : "azu #{VERSION} is the latest release")
        else
          ui.note("azu #{VERSION} is installed; #{@requested ? "" : "the latest release is "}#{target}#{" is older" if @requested}")
        end
        success
      end

      private def report(target : String, latest : String?, method : SelfUpdate::Method, path : String) : Result
        return document(target, latest, false, method, path) if json?

        ui.note("azu #{target} is installed (was #{VERSION}): #{path}")
        success
      end

      private def document(target : String, latest : String?, available : Bool, method : SelfUpdate::Method? = nil, path : String? = nil) : Result
        stdout.puts({v: 1, current: VERSION, latest: latest, target: target, update_available: available,
                     updated: !method.nil?, method: method.try(&.to_s.downcase), path: path}.to_json)
        success
      end

      # With --json stdout holds the document alone, so the steps are not printed.
      private def reporter : UI::Reporter
        @reporter ||= json? ? UI::Plain.new(IO::Memory.new) : ui
      end

      @reporter : UI::Reporter?

      protected def help_notes : String
        <<-HELP
          Downloads the release's binary for this system, checks it against the release's SHA256SUMS, runs it once and
          puts it in the place of the installed one. Where a release has no binary for the system it builds the
          release from source, which needs git, Crystal and shards and takes a few minutes. When anything fails the
          installed azu is left as it was. It needs curl, and sudo when azu is installed in a system directory.

          On a terminal, other commands say when a newer release exists; they ask GitHub at most once a day, in the
          background. AZU_NO_UPDATE_CHECK=1 turns that off.

          --json prints {"v", "current", "latest", "target", "update_available", "updated", "method", "path"}.
          `latest` is null with --version; `method` is "binary" or "source" after an update.

          Exit codes: 0 updated, nothing to update, or --check answered; 1 the update failed; 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu update", "azu update --check", "azu update --version 0.1.90", "sudo azu update"]
      end
    end
  end
end
