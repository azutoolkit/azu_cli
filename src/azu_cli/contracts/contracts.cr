require "json"
require "../scratch_file"

module AzuCLI
  # `azu.contracts.lock`: what the application promises, pinned. Azu's `Azu::Contract::Lock` (azu/contract, azu
  # 1.11.0 and later) lists every `expects`/`ensures`/`invariant` contract, every request `validate` rule and the
  # OpenAPI document, each with the SHA-256 of its text. `azu verify` compares that list with the lockfile and fails
  # with `spec_mutation` when a promise was added, removed or changed; `azu contracts:accept` writes the list.
  module Contracts
    FILE   = "azu.contracts.lock"
    MARKER = "AZU_CONTRACTS_JSON:"
    # The file an azu with contracts installs; without it the project's azu cannot list them.
    MODULE = "lib/azu/src/azu/contract/contract.cr"

    alias Runner = Proc(String, Array(String), Hash(String, String?)?, {String, Int32})

    class Error < Exception
    end

    # One promise, as `Azu::Contract::Lock::Entry` writes it.
    record Entry, symbol : String, kind : String, text : String, sha256 : String do
      include JSON::Serializable
    end

    # How one promise differs from the lockfile: `added`, `removed` or `changed`, with the text before and after.
    record Change, symbol : String, kind : String, change : String, before : String?, after : String? do
      include JSON::Serializable

      # The lines a person reads: `- before` and `+ after`, each cut at `WIDTH` characters (the OpenAPI document is one
      # long line; `--json` carries the whole text).
      def lines : Array(String)
        lines = ["#{change} #{symbol}"]
        before.try { |text| lines << "  - #{Change.cut(text)}" }
        after.try { |text| lines << "  + #{Change.cut(text)}" }
        lines
      end

      WIDTH = 160

      def self.cut(text : String) : String
        text.size > WIDTH ? "#{text[0, WIDTH]}... (#{text.size - WIDTH} more characters; --json has the whole text)" : text
      end
    end

    # Whether the project's installed azu can list its contracts.
    def self.available?(dir : String = ".") : Bool
      File.exists?(File.join(dir, MODULE))
    end

    # The entries of the lockfile at `path`, or nil when there is none.
    def self.read(path : String = FILE) : Array(Entry)?
      return unless File.exists?(path)
      parse_document(File.read(path))
    end

    def self.parse_document(content : String) : Array(Entry)
      entries = JSON.parse(content)["entries"]?.try(&.as_a?) || raise Error.new("#{FILE} has no \"entries\" list")
      entries.map { |entry| Entry.from_json(entry.to_json) }
    rescue ex : JSON::ParseException | JSON::SerializableError | TypeCastError
      raise Error.new("#{FILE} is not a contracts lockfile: #{ex.message}")
    end

    # The lockfile for `entries`: `{"v": 1, "entries": [...]}` with one entry per line, sorted, so a diff of the file
    # reads entry by entry. The same bytes as `Azu::Contract::Lock.to_json`.
    def self.document(entries : Array(Entry)) : String
      String.build do |io|
        io << %({"v": 1, "entries": [\n)
        entries.sort_by(&.symbol).each_with_index do |entry, index|
          io << ",\n" if index > 0
          io << "  " << entry.to_json
        end
        io << "\n]}\n"
      end
    end

    # What changed from `locked` to `current`, by symbol, in symbol order.
    def self.changes(locked : Array(Entry), current : Array(Entry)) : Array(Change)
      before = locked.to_h { |entry| {entry.symbol, entry} }
      after = current.to_h { |entry| {entry.symbol, entry} }
      (before.keys | after.keys).sort.compact_map do |symbol|
        old, new = before[symbol]?, after[symbol]?
        if old && new
          Change.new(symbol, new.kind, "changed", old.text, new.text) unless old.sha256 == new.sha256
        elsif new
          Change.new(symbol, new.kind, "added", nil, new.text)
        elsif old
          Change.new(symbol, old.kind, "removed", old.text, nil)
        end
      end
    end

    # The variable that names the file the script writes its entries to.
    OUTPUT = "AZU_CONTRACTS_OUTPUT"

    # The script that loads the application (its server is not started) and writes its entries to the file named by
    # `OUTPUT`, or prints them after `MARKER` without it. A file keeps the entries (the whole OpenAPI document among
    # them) out of the output the runner shows.
    def self.script(app_file : String) : String
      <<-CRYSTAL
        require "json"
        require #{app_file.inspect}
        require "azu/contract"

        if path = ENV["#{OUTPUT}"]?
          File.write(path, Azu::Contract::Lock.entries.to_json)
        else
          puts "#{MARKER}\#{Azu::Contract::Lock.entries.to_json}"
        end
        CRYSTAL
    end

    # The entries in the output of the script; the application may log around the marker line.
    def self.parse(output : String) : Array(Entry)
      line = output.lines.reverse!.find(&.starts_with?(MARKER)) || raise Error.new("the application did not report its contracts")
      Array(Entry).from_json(line.lchop(MARKER))
    rescue ex : JSON::ParseException | JSON::SerializableError
      raise Error.new("the contracts the application reported are not valid JSON: #{ex.message}")
    end

    # Compiles and runs the script from the project directory through `runner` and reads its entries.
    def self.current(app_file : String, runner : Runner, dir : String = Dir.current) : Array(Entry)
      raise Error.new("#{app_file} does not exist") unless File.exists?(File.join(dir, app_file))
      ScratchFile.with("tmp_contracts_", script(app_file), dir) do |path|
        report = "#{path}.json"
        begin
          output, code = runner.call("crystal", ["run", path], {OUTPUT => report} of String => String?)
          raise Error.new("the application could not be loaded to list its contracts:\n#{output.lines.last(20).join('\n')}") unless code.zero?
          File.exists?(report) ? parse("#{MARKER}#{File.read(report)}") : parse(output)
        ensure
          File.delete?(report)
        end
      end
    end
  end
end
