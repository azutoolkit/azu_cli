module AzuCLI
  module DevServer
    # Detects changed files by polling modification times and sizes (no inotify, so it works the same
    # everywhere and needs no dependency). `Watcher` scans only the places the app reads from; symlinked directories
    # are not followed (files inside them are not watched), symlinked files are.
    abstract class Polling
      alias Stamp = {Int64, Int64}

      @known = Hash(String, Stamp).new

      # The files watched now, with their modification time and size.
      private abstract def scan : Hash(String, Stamp)

      # Paths added, changed or removed since the last call (since the watcher was made, the first time).
      def poll : Array(String)
        current = scan
        changed = current.select { |path, stamp| @known[path]? != stamp }.keys
        changed.concat(@known.keys.reject { |path| current.has_key?(path) })
        @known = current
        changed.sort!
      end

      private def stamp(path : String) : Stamp?
        info = File.info(path)
        {info.modification_time.to_unix_ns.to_i64, info.size.to_i64} if info.file?
      rescue File::Error
        nil # removed between listing and stat
      end
    end

    # The places `azu dev` reads from, under the project root.
    class Watcher < Polling
      DIRECTORIES = ["src", "config", "public/templates"]
      ROOT_FILES  = /\A(shard\.(yml|lock)|\.env.*)\z/

      getter root : String

      def initialize(@root : String)
        @known = scan
      end

      private def scan : Hash(String, Stamp)
        stamps = Hash(String, Stamp).new
        DIRECTORIES.each { |directory| walk(directory, stamps) }
        Dir.each_child(root) { |name| record(name, stamps) if name.matches?(ROOT_FILES) }
        stamps
      end

      private def walk(relative : String, stamps : Hash(String, Stamp)) : Nil
        absolute = File.join(root, relative)
        return unless Dir.exists?(absolute)

        Dir.each_child(absolute) do |name|
          child = File.join(relative, name)
          path = File.join(root, child)
          next if File.symlink?(path) && File.directory?(path) # a link back up the tree would never end

          File.directory?(path) ? walk(child, stamps) : record(child, stamps)
        end
      rescue File::Error
        # a directory removed while scanning: the next poll sees the result
      end

      private def record(relative : String, stamps : Hash(String, Stamp)) : Nil
        if found = stamp(File.join(root, relative))
          stamps[relative] = found
        end
      end
    end

    # The files a list of glob patterns matches (`azu serve` and `azu test --watch`, whose patterns come from the
    # configuration).
    class GlobWatcher < Polling
      def initialize(@patterns : Array(String))
        @known = scan
      end

      private def scan : Hash(String, Stamp)
        stamps = Hash(String, Stamp).new
        @patterns.each do |pattern|
          Dir.glob(pattern).each do |path|
            if found = stamp(path)
              stamps[path] = found
            end
          end
        end
        stamps
      end
    end
  end
end
