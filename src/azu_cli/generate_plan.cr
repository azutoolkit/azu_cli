require "json"
require "digest/sha256"
require "file_utils"
require "./termination"

module AzuCLI
  # What `azu generate` would write, worked out before anything is written: the generator runs in a copy of the
  # project (a "shadow"), and the copy is compared with the project. Applying the plan copies exactly the files the
  # preview showed, and keeps an undo record outside the project.
  class GeneratePlan
    # Not copied into the shadow: dependencies, builds, history and databases are never what a generator writes.
    SKIP       = Set{"lib", "bin", ".git", "node_modules", "tmp", "log", ".crystal", ".shards"}
    SHADOW_ENV = "AZU_GENERATE_SHADOW"
    # Where a generator in the shadow leaves what the person has to know or do next, one JSON string per line.
    # Below tmp/, so it is never part of the plan.
    NOTES = "tmp/azu-generate-notes"

    enum Kind
      New
      Changed
    end

    record DiffLine, op : Char, number : Int32?, text : String

    # `before` is the digest of the project's file the plan was compared with, nil when there was none.
    record Entry, path : String, kind : Kind, lines : Int32, diff : Array(DiffLine), before : String? = nil

    # A file of the project is no longer what the preview showed.
    class Stale < Exception
      def initialize(paths : Array(String))
        super("Nothing was written: #{paths.join(", ")} changed while the preview was open. Generate again to see the new plan")
      end
    end

    getter shadow : String
    getter project : String
    getter entries : Array(Entry)
    getter output : String

    @given_notes : Array(String)

    def initialize(@shadow : String, @project : String, @entries : Array(Entry), @output : String, notes : Array(String) = [] of String)
      @given_notes = notes
    end

    def new_files : Array(Entry)
      entries.select(&.kind.new?)
    end

    def changed_files : Array(Entry)
      entries.select(&.kind.changed?)
    end

    def empty? : Bool
      entries.empty?
    end

    # Keeps *text* for the plan when this process is the shadow run; its own output is not shown.
    def self.note(text : String) : Nil
      return unless ENV[SHADOW_ENV]?
      Dir.mkdir_p(File.dirname(NOTES))
      File.open(NOTES, "a", &.puts(text.to_json))
    end

    # What the generator said the person has to know or do next.
    getter notes : Array(String) do
      path = File.join(shadow, NOTES)
      @given_notes + (File.exists?(path) ? File.read_lines(path).map { |line| String.from_json(line) } : [] of String)
    end

    # The exit code of the last generator that refused in the shadow (2 is a usage error).
    class_getter refusal_code : Int32 = 0

    # Why the generator refused in the shadow (its output), or the plan.
    def self.build(args : Array(String), project : String = Dir.current, executable : String = Process.executable_path || "azu") : GeneratePlan | String
      shadow = File.join(Dir.tempdir, "azu-shadow-#{Random::Secure.hex(6)}")
      Termination.with(-> { FileUtils.rm_rf(shadow) }) do
        copy_project(project, shadow)
        output = IO::Memory.new
        env = {SHADOW_ENV => "1", "AZU_UI" => "plain", "NO_COLOR" => "1"}
        status = Process.run(executable, ["generate"] + args, chdir: shadow, env: env, output: output, error: output)
        unless status.success?
          FileUtils.rm_rf(shadow)
          @@refusal_code = status.exit_code
          return output.to_s
        end
        new(shadow, project, compare(shadow, project), output.to_s)
      end
    end

    # A plan of *files* (path => content) worked out here rather than by a generator in a copy of the project.
    def self.of(files : Hash(String, String), notes : Array(String) = [] of String, project : String = Dir.current) : GeneratePlan
      shadow = File.join(Dir.tempdir, "azu-shadow-#{Random::Secure.hex(6)}")
      Dir.mkdir_p(shadow, 0o700)
      entries = files.compact_map do |path, content|
        target = File.join(shadow, path)
        Dir.mkdir_p(File.dirname(target))
        File.write(target, content)
        entry(path, content, File.join(project, path))
      end
      new(shadow, project, entries, "", notes)
    end

    def self.copy_project(from : String, to : String) : Nil
      Dir.mkdir_p(to, 0o700) # the copy holds the project's .env: no one else may read it
      copy_entries(from, to)
      # The compiler finds the shards through lib/: link it so the shadow can be type-checked.
      shards = File.join(from, "lib")
      File.symlink(File.realpath(shards), File.join(to, "lib")) if Dir.exists?(shards)
    end

    private def self.copy_entries(from : String, to : String) : Nil
      Dir.each_child(from) do |name|
        next if skipped?(name)
        source = File.join(from, name)
        next if File.symlink?(source)
        if File.directory?(source)
          next if File.exists?(File.join(source, "CACHEDIR.TAG")) # a build folder, such as cargo's
          destination = File.join(to, name)
          Dir.mkdir_p(destination)
          copy_entries(source, destination)
        else
          File.copy(source, File.join(to, name))
        end
      end
    end

    # What the shadow never holds, at any depth.
    def self.skipped?(name : String) : Bool
      SKIP.includes?(name) || storage_file?(name)
    end

    private def self.storage_file?(name : String) : Bool
      name.matches?(/\.(?:db|sqlite|sqlite3)(?:-wal|-shm|-journal)?\z/i)
    end

    def self.compare(shadow : String, project : String) : Array(Entry)
      entries = [] of Entry
      Dir.glob(File.join(shadow, "**", "*"), match: File::MatchOptions::DotFiles).sort.each do |path|
        next unless File.file?(path)
        relative = Path[path].relative_to(shadow).to_s
        next if relative.split('/').any? { |part| SKIP.includes?(part) } || storage_file?(File.basename(path))
        theirs = File.join(project, relative)
        if File.symlink?(theirs)
          Logger.warn("#{relative} is a symlink; generated changes were skipped. Configure it manually.")
          next
        end
        entry(relative, File.read(path), theirs).try { |entry| entries << entry }
      end
      entries
    end

    # What writing *written* to *theirs*, the project's file at *relative*, changes; nil when it is the same.
    private def self.entry(relative : String, written : String, theirs : String) : Entry?
      if !File.exists?(theirs)
        Entry.new(relative, Kind::New, written.lines.size, shown(relative, written).first(400).map_with_index { |line, index| DiffLine.new('+', index + 1, line) })
      elsif (before = File.read(theirs)) != written
        Entry.new(relative, Kind::Changed, written.lines.size, Diff.lines(shown(relative, before), shown(relative, written)), Undo.digest(before))
      end
    end

    # The lines a preview may show: those of an environment file without their values, which are secrets.
    # `.env.example` holds none.
    private def self.shown(path : String, content : String) : Array(String)
      return ["(binary, #{content.bytesize} bytes)"] unless content.valid_encoding?
      name = File.basename(path)
      return content.lines unless name == ".env" || (name.starts_with?(".env.") && name != ".env.example")
      content.lines.map { |line| line.sub(/^(\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*\s*=).+/, "\\1(hidden)") }
    end

    # Type-checks the shadow's main target; nil when it compiles, else the compiler's output.
    def type_check(main : String = GeneratePlan.main_file(shadow)) : String?
      output = IO::Memory.new
      process = Process.new("crystal", ["build", main, "--no-codegen", "--no-color"], chdir: shadow, output: output, error: output)
      @checker = process
      status = process.wait
      status.success? ? nil : output.to_s
    rescue IO::Error
      "crystal not found on PATH"
    ensure
      @checker = nil
    end

    @checker : Process?

    # The main file of the first target in shard.yml, else src/<name>.cr.
    def self.main_file(directory : String) : String
      shard = File.join(directory, "shard.yml")
      if File.exists?(shard)
        yaml = YAML.parse(File.read(shard))
        if (targets = yaml["targets"]?.try(&.as_h?)) && (first = targets.values.first?)
          return first["main"].as_s.lchop("./")
        end
        return "src/#{yaml["name"].as_s}.cr" if yaml["name"]?
      end
      "src/#{File.basename(directory)}.cr"
    rescue YAML::ParseException
      "src/#{File.basename(directory)}.cr"
    end

    # The files of the project that are no longer what the plan was compared with.
    def stale : Array(String)
      entries.reject { |entry| Undo.current_digest(File.join(project, entry.path)) == entry.before }.map(&.path)
    end

    # Copies the plan's files into the project, after saving an undo record. Returns the record's directory. Raises
    # `Stale`, before anything is written, when a file was edited since the preview compared it. The record is complete
    # before the first file is written, so `azu undo` also reverts a run that stopped half way.
    def apply(command : String) : String
      changed = stale
      raise Stale.new(changed) unless changed.empty?

      record = Undo.record_directory(project)
      manifest = Undo::Manifest.new(command, Time.utc.to_rfc3339, [] of Undo::FileRecord)
      entries.each do |entry|
        target = File.join(project, entry.path)
        backup = nil
        if entry.kind.changed?
          backup = File.join(record, "before", entry.path)
          Dir.mkdir_p(File.dirname(backup))
          File.copy(target, backup)
        end
        content = File.read(File.join(shadow, entry.path))
        manifest.files << Undo::FileRecord.new(entry.path, entry.kind.new?, Undo.digest(content), backup ? Path[backup].relative_to(record).to_s : nil)
      end
      File.write(File.join(record, "manifest.json"), manifest.to_pretty_json)
      entries.each do |entry|
        source = File.join(shadow, entry.path)
        write_atomically(File.join(project, entry.path), File.read(source), File.info(source).permissions)
      end
      record
    end

    # Removes the shadow, and stops a type-check of it that is still running.
    def cleanup : Nil
      @checker.try { |process| ProcessTree.terminate(process) rescue nil }
      FileUtils.rm_rf(shadow)
    end

    private def write_atomically(path : String, content : String, permissions : File::Permissions) : Nil
      Dir.mkdir_p(File.dirname(path))
      temporary = "#{path}.azu-#{Random::Secure.hex(4)}"
      File.write(temporary, content, perm: permissions.value)
      File.rename(temporary, path)
    ensure
      File.delete(temporary) if temporary && File.exists?(temporary)
    end

    # A line diff (longest common subsequence) shown as hunks with two lines of context; large files fall back to
    # "everything after the first difference".
    module Diff
      CONTEXT =         2
      LIMIT   = 4_000_000

      def self.lines(before : Array(String), after : Array(String)) : Array(DiffLine)
        return naive(before, after) if before.size.to_i64 * after.size > LIMIT

        ops = edit_script(before, after)
        hunks(ops)
      end

      private def self.edit_script(a : Array(String), b : Array(String)) : Array(DiffLine)
        n, m = a.size, b.size
        table = Array.new(n + 1) { Array.new(m + 1, 0) }
        (n - 1).downto(0) do |i|
          (m - 1).downto(0) do |j|
            table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : Math.max(table[i + 1][j], table[i][j + 1])
          end
        end
        ops = [] of DiffLine
        i = j = 0
        while i < n || j < m
          if i < n && j < m && a[i] == b[j]
            ops << DiffLine.new(' ', j + 1, b[j])
            i += 1
            j += 1
          elsif j < m && (i >= n || table[i][j + 1] >= table[i + 1][j])
            ops << DiffLine.new('+', j + 1, b[j])
            j += 1
          else
            ops << DiffLine.new('-', nil, a[i])
            i += 1
          end
        end
        ops
      end

      # Keeps the changed lines and CONTEXT lines around them; a gap is marked with a '~' line.
      private def self.hunks(ops : Array(DiffLine)) : Array(DiffLine)
        keep = Array.new(ops.size, false)
        ops.each_with_index do |op, index|
          next if op.op == ' '
          ((index - CONTEXT)..(index + CONTEXT)).each { |near| keep[near] = true if 0 <= near < ops.size }
        end
        result = [] of DiffLine
        skipped = false
        ops.each_with_index do |op, index|
          if keep[index]
            result << DiffLine.new('~', nil, "…") if skipped && !result.empty?
            result << op
            skipped = false
          else
            skipped = true
          end
        end
        result
      end

      private def self.naive(before : Array(String), after : Array(String)) : Array(DiffLine)
        first = (0...Math.min(before.size, after.size)).find { |index| before[index] != after[index] } || Math.min(before.size, after.size)
        after[first..].first(200).map_with_index { |line, offset| DiffLine.new('+', first + offset + 1, line) }
      end
    end
  end

  # `azu undo`: the records `azu generate` keeps, outside the project, in $XDG_STATE_HOME/azu/<project>/undo/.
  module Undo
    record FileRecord, path : String, created : Bool, digest : String, backup : String? do
      include JSON::Serializable
    end

    class Manifest
      include JSON::Serializable

      getter command : String
      getter at : String
      getter files : Array(FileRecord)

      def initialize(@command : String, @at : String, @files : Array(FileRecord))
      end
    end

    def self.state_root : String
      base = ENV["XDG_STATE_HOME"]?.presence || File.join(ENV["HOME"]? || Dir.tempdir, ".local", "state")
      File.join(base, "azu")
    end

    def self.project_directory(project : String) : String
      real = File.realpath(project)
      File.join(state_root, "#{File.basename(real)}-#{Digest::SHA256.hexdigest(real)[0, 12]}", "undo")
    end

    def self.record_directory(project : String) : String
      directory = File.join(project_directory(project), Time.utc.to_s("%Y%m%d%H%M%S%6N"))
      Dir.mkdir_p(directory, 0o700)
      directory
    end

    # Records, newest first.
    def self.records(project : String) : Array(String)
      directory = project_directory(project)
      return [] of String unless Dir.exists?(directory)
      Dir.children(directory).sort.reverse!.map { |name| File.join(directory, name) }.select { |path| File.exists?(File.join(path, "manifest.json")) }
    end

    def self.digest(content : String) : String
      Digest::SHA256.hexdigest(content)
    end

    # nil when there is no such file.
    def self.current_digest(path : String) : String?
      File.exists?(path) ? digest(File.read(path)) : nil
    end

    record Step, path : String, action : String, ok : Bool, reason : String? = nil

    # What undoing `record` does, file by file. A file edited since it was generated is left alone.
    def self.steps(record : String, project : String) : Array(Step)
      manifest = Manifest.from_json(File.read(File.join(record, "manifest.json")))
      manifest.files.map do |file|
        target = File.join(project, file.path)
        current = current_digest(target)
        action = file.created ? "delete" : "restore"
        if current.nil?
          Step.new(file.path, action, false, "already gone")
        elsif current != file.digest
          Step.new(file.path, action, false, "changed since it was generated: left as it is")
        else
          Step.new(file.path, action, true)
        end
      end
    end

    # Removes the directories a deleted file leaves empty, up to (not including) the project.
    private def self.prune_empty_directories(directory : String, project : String) : Nil
      root = File.realpath(project)
      while Dir.exists?(directory) && Dir.empty?(directory) && File.realpath(directory) != root && File.realpath(directory).starts_with?(root)
        Dir.delete(directory)
        directory = File.dirname(directory)
      end
    end

    def self.manifest(record : String) : Manifest
      Manifest.from_json(File.read(File.join(record, "manifest.json")))
    end

    # Where the originals of files an undo skipped are kept, beside the records.
    def self.kept_directory(record : String) : String
      File.join(File.dirname(File.dirname(record)), "kept", File.basename(record))
    end

    # Applies the steps that are safe and removes the record. When a changed file was skipped because it was edited, the
    # record holds its only original, so it moves to `kept_directory` instead.
    def self.apply(record : String, project : String) : Array(Step)
      manifest = manifest(record)
      steps = steps(record, project)
      steps.each_with_index do |step, index|
        next unless step.ok
        file = manifest.files[index]
        target = File.join(project, file.path)
        if file.created
          File.delete(target)
          prune_empty_directories(File.dirname(target), project)
        elsif backup = file.backup
          File.copy(File.join(record, backup), target)
        end
      end
      if steps.zip(manifest.files).any? { |step, file| !step.ok && file.backup }
        kept = kept_directory(record)
        Dir.mkdir_p(File.dirname(kept), 0o700)
        File.rename(record, kept)
      else
        FileUtils.rm_rf(record)
      end
      steps
    end
  end
end
