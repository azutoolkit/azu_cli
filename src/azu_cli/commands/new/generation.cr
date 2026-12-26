require "../new"

module AzuCLI
  module Commands
    # What `azu new` does once it knows the answers: render the project, then git, shards and the type-check.
    class New < Base
      private def generate_project
        ui.task("Files") do |task|
          # Create the generator
          generator = AzuCLI::Generate::Project.new(
            project: @project_name,
            module_name: @module_name,
            author: @author,
            email: @email,
            license: @license,
            project_type: base_type,
            database: @database,
            test_framework: @test_framework,
            ci_setup: @ci_setup,
            docker_support: @docker_support,
            git_init: @git_init,
            include_example: @include_example,
            include_joobq: @include_joobq,
            env: "development",
            frontend: @frontend
          )

          # Generate the project in the target directory
          # The directory is closed to others while the files are written, so the .env (secrets) is never briefly
          # readable; it is opened up afterwards like any project directory.
          Dir.mkdir_p(@project_name, 0o700)
          generator.render(@project_name, force: false, interactive: false, list: false, color: true)
          generator.render_frontend(@project_name)
          AzuCLI::AgentFiles.new(@project_name, @module_name, base_type, agents: agentic?, native: @native).write(@project_name) if @agent_files
          add_agentic_parts if agentic?
          add_window if @native
          File.chmod(@project_name, 0o755)

          # Remove JoobQ files if not included
          unless @include_joobq
            remove_joobq_files
          end
          task.finish(detail: "#{count_files(@project_name)} written into ./#{@project_name}")
        end

        env_file = File.join(@project_name, ".env")
        if File.exists?(env_file)
          ui.task("Secrets") do |task|
            File.chmod(env_file, 0o600) # it holds the generated secrets
            names = File.read_lines(env_file).compact_map { |line| line.split('=', 2).first.strip if line.includes?("_SECRET=") }
            task.finish(detail: ".env (0600)#{names.empty? ? "" : " · #{names.join(", ")}"}")
          end
        end
      end

      # The generators read the project they write into, so they run inside it.
      private def add_agentic_parts
        Dir.cd(@project_name) do
          AzuCLI::Generate::Agentic.new(@module_name, example: @include_example).render
        end
      end

      private def add_window
        Dir.cd(@project_name) { AzuCLI::Generate::Native.new(@module_name).render(".") }
      end

      private def count_files(directory : String) : Int32
        Dir.glob(File.join(directory, "**", "*"), match: File::MatchOptions::DotFiles).count { |path| File.file?(path) }
      end

      private def remove_joobq_files
        Dir.cd(@project_name) do
          # Remove JoobQ-related files
          File.delete("config/jobs.yml") if File.exists?("config/jobs.yml")
          File.delete("src/initializers/joobq.cr") if File.exists?("src/initializers/joobq.cr")
          File.delete("src/worker.cr") if File.exists?("src/worker.cr")

          # Remove jobs directory if it exists and is empty
          if Dir.exists?("src/jobs")
            begin
              Dir.children("src/jobs").each do |file|
                File.delete(File.join("src/jobs", file))
              end
              Dir.delete("src/jobs")
            rescue
              # Directory not empty or other error - skip
            end
          end
        rescue
          # Silently ignore errors - files may not exist
        end
      end

      private def post_generation_tasks
        Dir.cd(@project_name) do
          ui.task("Git", "init + first commit") do |task|
            next task.skip("--no-git") unless @git_init
            next task.fail("git not found on PATH") unless Process.find_executable("git")

            ok = run_quiet("git", ["init"]) && run_quiet("git", ["add", "."]) &&
                 run_quiet("git", ["commit", "-m", "Initial commit"])
            ok ? task.finish(detail: "init + 1 commit") : task.fail("git commit failed (is user.name set?)")
          end

          shards_ok = ui.task("Shards", "install") { |task| install_shards(task) }
          ui.warn("Failed to install dependencies. Run 'shards install' manually.") unless shards_ok

          ui.task("Type-check", "crystal build --no-codegen") do |task|
            next task.skip("needs the shards") unless shards_ok

            output = IO::Memory.new
            status = Process.run("crystal", ["build", "src/#{main_file}", "--no-codegen"], output: output, error: output)
            if status.success?
              task.finish(detail: "src/#{main_file}")
            else
              task.fail("src/#{main_file} does not compile")
              ui.warn("Project may have compilation issues. Check with 'crystal build'.")
              output.to_s.lines.last(8).each { |line| ui.note("  #{line}") }
            end
          rescue IO::Error
            task.fail("crystal not found on PATH")
          end
        end
      end

      # `shards install`, counting the shards as they install; true when it succeeds.
      private def install_shards(task : UI::Task) : Bool
        reader, writer = IO.pipe
        process = Process.new("shards", ["install"], output: writer, error: writer)
        writer.close
        installed = 0
        tail = [] of String
        reader.each_line do |line|
          tail = (tail << line).last(8)
          if line.includes?("Installing")
            installed += 1
            task.progress(installed)
          end
          task.note = line.sub(/\AI: /, "").strip if line.starts_with?("I: ") || line.includes?("Fetching")
        end
        status = process.wait
        if status.success?
          task.finish(detail: "#{installed} installed")
        else
          task.fail("shards install failed")
          tail.each { |line| ui.note("  #{line}") }
        end
        status.success?
      rescue IO::Error
        task.fail("shards not found on PATH")
        false
      end

      private def run_quiet(command : String, args : Array(String)) : Bool
        Process.run(command, args, output: Process::Redirect::Close, error: Process::Redirect::Close).success?
      rescue IO::Error
        false
      end
    end
  end
end
