require "random/secure"

module AzuCLI
  module Generate
    # The edits a generator makes to files the project already has: a `require` in the app file, the handler chain,
    # the worker, `.env` and `.env.example`. Each edit goes in at a line `azu new` wrote, and once. A file without
    # that line is left alone, and `advice` says what to add by hand.
    class AppWiring
      HANDLERS_START = /^(  def self\.handlers : Array\(HTTP::Handler\)\n    \[\n)/m
      HANDLERS_END   = /^    \] of HTTP::Handler\n  end$/m
      WORKER_START   = /^(?:# Starts the queues and blocks\n)?JoobQ\.forge$/m
      INITIALIZERS   = %(require "./initializers/**")

      getter root : String
      # The files that were edited, as paths in the project.
      getter changed = [] of String
      # What the person has to add, because a file has no line to add it at.
      getter advice = [] of String

      def initialize(@root : String)
      end

      # The app file (`src/<project>.cr`): the one that loads the initializers and lists the handlers.
      def main_file : String?
        Dir.glob(File.join(root, "src", "*.cr")).sort.find { |path| File.read(path).includes?(INITIALIZERS) }.try { |path| relative(path) }
      end

      # Requires every file of `src/<directory>` in the app file, before the first of the *before* directories that is
      # required there.
      def require_directory(directory : String, before : Array(String)) : Nil
        line = %(require "./#{directory}/**")
        edit(main_file, "Add `#{line}` to the app file, before the endpoints") do |source|
          next source if source.lines.any? { |existing| existing.strip == line }
          anchor = before.map { |name| %(require "./#{name}/**") }.find { |text| source.lines.includes?(text) }
          anchor ? source.sub(/^#{Regex.escape(anchor)}$/m, "#{line}\n#{anchor}") : nil
        end
      end

      # Requires every file of `src/<directory>` in the app file after everything else of the app.
      def require_last(directory : String) : Nil
        line = %(require "./#{directory}/**")
        edit(main_file, "Add `#{line}` at the end of the app file") do |source|
          next source if source.lines.any? { |existing| existing.strip == line }
          source.sub(%(\nrequire "./endpoints/**"\n), %(\nrequire "./endpoints/**"\n#{line}\n)) if source.includes?(%(\nrequire "./endpoints/**"\n))
        end
      end

      # Puts *first* at the head of the app's handlers and *last* at their end. *marker* says they are there already.
      def handlers(first : String, last : String, marker : String) : Nil
        help = "Add before every other handler of the app (before CSRF):\n#{first}\nand after them:\n#{last}"
        edit(main_file, help) do |source|
          next source if source.includes?(marker)
          start = source.match(HANDLERS_START) || next
          finish = source.match(HANDLERS_END, start.end(0)) || next
          String.build do |io|
            io << source[0...start.end(0)]
            first.each_line { |line| io << "      " << line << '\n' }
            io << source[start.end(0)...finish.begin(0)]
            last.each_line { |line| io << "      " << line << '\n' }
            io << source[finish.begin(0)..]
          end
        end
      end

      # Puts *lines* before `JoobQ.forge` in the worker, which has to load the whole app: a run's steps use its models.
      def worker(lines : String, marker : String) : Nil
        app = main_file.try { |path| File.basename(path, ".cr") }
        edit("src/worker.cr", "Load the app in the worker process and add, before `JoobQ.forge`:\n#{lines.rstrip}") do |source|
          next source if source.includes?(marker)
          next unless app && source.matches?(/^require "\.\/#{Regex.escape(app)}"$/m) && source.matches?(WORKER_START)
          source.sub(WORKER_START) { |start| "#{lines}#{start}" }
        end
      end

      # Adds *lines* to `.env.example`, the list of settings the app reads, unless it names *setting*.
      def document_setting(setting : String, lines : String) : Nil
        path = ".env.example"
        return unless File.exists?(absolute(path))
        edit(path, "") do |source|
          source.matches?(/^#?\s*#{setting}=/m) ? source : "#{source.rstrip}\n\n#{lines}"
        end
      end

      # Puts a random *setting* into the git-ignored `.env`, unless it has a value there. It is never printed.
      def secret(setting : String) : Nil
        path = absolute(".env")
        if File.symlink?(path)
          advice << ".env is a symlink: set #{setting} yourself, a random value (openssl rand -hex 32)"
          return
        end
        content = File.exists?(path) ? File.read(path) : ""
        line = "#{setting}=#{Random::Secure.hex(32)}"
        empty = /^#{setting}=[ \t]*$/m # as in a copy of .env.example
        if content.matches?(empty)
          content = content.sub(empty, line)
        elsif content.matches?(/^\s*(?:export\s+)?#{setting}\s*=/m)
          return
        else
          separator = content.empty? || content.ends_with?('\n') ? "" : "\n"
          content = "#{content}#{separator}#{line}\n"
        end
        File.write(path, content, perm: 0o600)
        File.chmod(path, 0o600)
        changed << ".env"
      end

      # Writes *path* with *content* unless the project has it.
      def file(path : String, content : String) : Nil
        target = absolute(path)
        return if File.exists?(target)
        Dir.mkdir_p(File.dirname(target))
        File.write(target, content)
        changed << path
      end

      # Writes *content* over *path*, for a caller that knows what is there.
      def replace(path : String, content : String) : Nil
        File.write(absolute(path), content)
        changed << path unless changed.includes?(path)
      end

      # The block gets the file's text and gives the new one, the same one (nothing to do) or nil (no line to edit at).
      def edit(path : String?, help : String, & : String -> String?) : Nil
        unless path && File.exists?(absolute(path))
          advice << help
          return
        end
        source = File.read(absolute(path))
        edited = yield source
        if edited.nil?
          advice << help
        elsif edited != source
          File.write(absolute(path), edited)
          changed << path unless changed.includes?(path)
        end
      end

      private def absolute(path : String) : String
        File.join(root, path)
      end

      private def relative(path : String) : String
        Path[path].relative_to(root).to_s
      end
    end

    # A generator that writes its own files and wires them into the app. A subclass gives `files` and `wire`.
    abstract class AppFiles
      # The types a request contract, a tool's schema and a model's answer all carry.
      FIELD_TYPES = %w[string text int32 integer int64 float32 float64 float bool boolean]

      getter app_module : String

      def initialize(@app_module : String)
      end

      # Path => content.
      abstract def files : Hash(String, String)

      protected abstract def wire(wiring : AppWiring) : Nil

      # Writes the files below *root* and wires them in. Refuses to replace a file unless *force*.
      def render(root : String, force : Bool = false) : AppWiring
        files = self.files
        existing = files.keys.select { |path| File.exists?(File.join(root, path)) }
        unless existing.empty? || force
          raise ArgumentError.new("#{existing.join(", ")} already exist#{existing.size == 1 ? "s" : ""}: pass --force to replace")
        end
        files.each do |path, content|
          target = File.join(root, path)
          Dir.mkdir_p(File.dirname(target))
          File.write(target, content)
        end
        AppWiring.new(root).tap { |wiring| wire(wiring) }
      end

      # Why *attributes* cannot be the fields, if they cannot.
      def self.fields_error(attributes : Hash(String, String)) : String?
        attributes.each do |name, type|
          field = Field.new(name, type)
          message = Field.name_error(name) || field.type_error(FIELD_TYPES)
          return message if message
          return "Field '#{name}' takes a type only, not '#{field.modifiers.join(":")}'" unless field.modifiers.empty?
        end
        nil
      end

      # A value of the field's type, as Crystal source, for a spec.
      protected def sample(field : Field) : String
        case field.crystal_type.chomp('?')
        when "String"             then field.name.inspect
        when "Bool"               then "true"
        when "Float32", "Float64" then "1.5"
        else                           "1"
        end
      end

      protected def words(name : String) : String
        name.tr("_", " ").strip
      end

      protected def title(name : String) : String
        words(name).capitalize
      end
    end
  end
end
