require "./base"
require "../generate_plan"
require "../ui"

module AzuCLI
  module Commands
    # Reverts the last `azu generate` that wrote through the preview: deletes the files it created and restores the
    # files it changed, except those edited since.
    class Undo < Base
      @dry_run = false
      @list = false

      protected def options(parser : OptionParser) : Nil
        parser.on("--dry-run", "Show what it would do") { @dry_run = true }
        parser.on("--list", "List the records, newest first") { @list = true }
      end

      def initialize
        super("undo", "Revert the files of the last azu generate")
      end

      def execute : Result
        return usage_error("azu undo takes no arguments (got #{positional.join(" ")})") unless positional.empty?

        records = AzuCLI::Undo.records(Dir.current)
        return list(records) if @list
        return Result.error("Nothing to undo: no azu generate wrote here through its preview") if records.empty?

        record = records.first
        manifest = AzuCLI::Undo.manifest(record)
        kept = AzuCLI::Undo.kept_directory(record)
        steps = @dry_run ? AzuCLI::Undo.steps(record, Dir.current) : AzuCLI::Undo.apply(record, Dir.current)
        originals = Dir.exists?(kept) ? File.join(kept, "before") : nil
        if json?
          stdout.puts({command: manifest.command, at: manifest.at, dry_run: @dry_run, originals: originals,
                       steps: steps.map { |step| {action: step.action, path: step.path, done: step.ok, reason: step.reason} }}.to_json)
          return success
        end
        lines = steps.map do |step|
          if step.ok
            [UI::Seg["✔ ", UI::Token::Green], UI::Seg["#{step.action} ", UI::Token::Muted], UI::Seg[step.path]]
          else
            [UI::Seg["▲ ", UI::Token::Amber], UI::Seg["#{step.path}: ", UI::Token::Text], UI::Seg[step.reason.to_s, UI::Token::Muted]]
          end
        end
        verb = @dry_run ? "Would undo" : "Undid"
        ui.panel("#{verb}: #{manifest.command}", lines, badge: manifest.at, tone: steps.all?(&.ok) ? UI::Token::Green : UI::Token::Amber)
        ui.note("The files as they were before azu generate are kept in #{originals}") if originals
        success
      end

      def native_json? : Bool
        true
      end

      private def list(records : Array(String)) : Result
        if json?
          stdout.puts(records.map { |record| AzuCLI::Undo.manifest(record) }.map { |manifest| {command: manifest.command, at: manifest.at, files: manifest.files.size} }.to_json)
          return success
        end
        if records.empty?
          stdout.puts "No undo records for this project"
        else
          records.each do |record|
            manifest = AzuCLI::Undo.manifest(record)
            stdout.puts "#{manifest.at}  #{manifest.files.size.to_s.rjust(3)} files  #{manifest.command}"
          end
        end
        success
      end

      protected def help_notes : String
        <<-HELP
          Reverts the last `azu generate` that wrote its files through the preview (on a terminal, or with --yes):
          deletes the files it created and puts back the files it changed. A file you edited since it was generated
          is left as it is and listed, and its original is kept (the command says where). The records live outside the project, in $XDG_STATE_HOME/azu (default
          ~/.local/state/azu).

          Exit codes: 0 done, 1 nothing to undo, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu undo --dry-run", "azu undo", "azu undo --list"]
      end
    end
  end
end
