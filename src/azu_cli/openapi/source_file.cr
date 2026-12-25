require "../logger"

module AzuCLI
  module OpenAPI
    # The files the OpenAPI generators write.
    module SourceFile
      # Writes what the block returns to *path* and returns the path, or nil when the file is there already and stays
      # as it is. *kind* names it in the messages ("model").
      def self.write(kind : String, path : String, force : Bool, & : -> String) : String?
        if File.exists?(path) && !force
          Logger.warn("#{kind.capitalize} file already exists: #{path} (use --force to overwrite)")
          return
        end

        content = yield
        Dir.mkdir_p(File.dirname(path))
        File.write(path, content)
        Logger.success("✓ Generated #{kind}: #{path}")
        path
      end

      # Runs `crystal tool format` on *paths*, so a project's own format check accepts them. Without a crystal that
      # can, the files stay as they were written and a warning gives the command.
      def self.format(paths : Array(String), crystal : String = "crystal") : Bool
        return true if paths.empty?

        error = IO::Memory.new
        formatted = begin
          Process.run(crystal, ["tool", "format"] + paths, error: error).success?
        rescue ex : IO::Error
          error << ex.message
          false
        end
        return true if formatted

        reason = error.to_s.lines.find(&.presence).try { |line| " (#{line.strip})" }
        Logger.warn("The generated files are not formatted#{reason}. Run: crystal tool format #{paths.join(' ')}")
        false
      end
    end
  end
end
