require "json"
require "./base"
require "./verify"
require "../contracts/contracts"
require "../utils"

module AzuCLI
  module Commands
    # Writes what the application promises to `azu.contracts.lock`, after showing what changed. This is the step a
    # person takes once they have read the changes `azu verify` reported as `spec_mutation`.
    class ContractsAccept < Base
      @dry_run = false
      @yes = false

      property runner : Contracts::Runner = Verify::DEFAULT_RUNNER

      def initialize
        super("contracts:accept", "Pin the app's contracts, validate rules and OpenAPI document in azu.contracts.lock")
      end

      def native_json? : Bool
        true
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--dry-run", "Show the changes, write nothing") { @dry_run = true }
        parser.on("--yes", "Write without asking") { @yes = true }
      end

      def execute : Result
        return usage_error("contracts:accept takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return Result.error("The installed azu cannot list contracts: azu/contract needs azu 1.11.0 or later (#{Contracts::MODULE} is missing)") unless Contracts.available?

        current = Contracts.current("./src/#{Utils.project_name}.cr", runner)
        locked = Contracts.read
        changes = Contracts.changes(locked || [] of Contracts::Entry, current)
        return report(changes, written: false) if (changes.empty? && locked) || @dry_run

        if refusal = confirmation("Accept #{changes.size} change(s) to what the app promises and write #{Contracts::FILE}?", @yes || @dry_run)
          return refusal
        end
        File.write(Contracts::FILE, Contracts.document(current))
        report(changes, written: true)
      rescue ex : Contracts::Error
        Result.error(ex.message || "the contracts could not be read")
      end

      private def report(changes : Array(Contracts::Change), written : Bool) : Result
        if json?
          stdout.puts({v: 1, file: Contracts::FILE, dry_run: @dry_run, written: written, changes: changes}.to_json)
        elsif changes.empty?
          stdout.puts "#{Contracts::FILE} is up to date"
        else
          changes.each { |change| stdout.puts change.lines.join('\n') }
          stdout.puts(written ? "Wrote #{Contracts::FILE} (#{changes.size} change(s))" : "#{changes.size} change(s); nothing written")
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          Compiles and loads src/<project>.cr (the server is not started), asks azu/contract for every contract,
          request validate rule and the OpenAPI document, and writes them to azu.contracts.lock with the SHA-256
          of each. Before writing it lists what changed since the file was last written: azu verify fails with
          spec_mutation until these changes are accepted. Accepting is a person's decision: an agent shows the
          changes (--dry-run) and leaves the writing to them. Without a terminal it needs --yes.

          Needs azu 1.11.0 or later in lib/azu. With --json stdout is one document:
          {v, file, dry_run, written, changes: [{symbol, kind, change, before, after}]}.

          Exit codes: 0 done (or nothing changed), 1 the app could not be loaded, 2 invalid usage or no --yes
          without a terminal.
          HELP
      end

      def examples : Array(String)
        ["azu contracts:accept --dry-run", "azu contracts:accept", "azu contracts:accept --yes --json"]
      end
    end
  end
end
