require "../generate"

module AzuCLI
  module Commands
    # `azu generate native`: a desktop window for a web project.
    class Generate < Base
      private def generate_native : Result
        if ProjectDetector.new.api_project?
          return error("A desktop window shows the app's pages: that is for web projects")
        end
        if Dir.exists?("lib/azu") && !File.exists?("lib/azu/src/azu/native/menu.cr")
          return error("This project's azu has no native windows: require azu `#{Generators::Native::AZU_VERSION}` in shard.yml, then update azu (`shards update azu`) and generate it again")
        end
        generator = Generators::Native.new(Utils.project_module_name)
        write_app_files(generator)
        note("Run npm install, then azu dev --native to work in the window and azu native:build to make an installer")
        note("Before the first release choose the app's own identifier in src-tauri/tauri.conf.json: people's data is kept under it")
        installed_app_needs.each { |need| note(need, warning: true) }
        success("Generated the desktop window successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      # What this project uses that a person's computer does not have. The window works in development all the same.
      private def installed_app_needs : Array(String)
        needs = [] of String
        unless ShardFile.dependency?("sqlite3")
          needs << "An installed app keeps its data in a SQLite file, and this project uses a database server: azu native:build refuses until it uses sqlite3"
        end
        if ShardFile.dependency?("joobq")
          needs << "An installed app has no Redis: jobs are not run there, and what enqueues one fails"
        end
        needs
      end
    end
  end
end
