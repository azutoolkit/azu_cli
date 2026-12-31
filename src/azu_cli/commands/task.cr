require "./base"
require "../generators/task"
require "../scratch_file"
require "../utils"

module AzuCLI
  module Commands
    # Runs a task of the app, or lists them (azu's `Azu::AppTasks`).
    class Task < Base
      # The file an azu with app tasks installs.
      MODULE = "lib/azu/src/azu/#{AzuCLI::Generate::Task::MODULE}"
      # How the command line starts the program; replaced in specs. The task prints to *output* as it goes.
      alias Runner = Proc(Array(String), IO, Int32)

      property runner : Runner = Runner.new { |args, output| ScratchFile.run("crystal", args, output: output, error: Process::Redirect::Inherit).exit_code }

      def initialize
        super("task", "List the app's tasks (src/tasks), or run one")
      end

      def self.available?(dir : String = ".") : Bool
        File.exists?(File.join(dir, MODULE))
      end

      # The list is a document of its own; what a task prints is wrapped by the CLI.
      def native_json? : Bool
        positional.empty?
      end

      def machine_output? : Bool
        true
      end

      protected def usage_arguments : String
        "[name] [arguments] [options]"
      end

      protected def help_notes : String
        <<-HELP
          Without a name the tasks are listed. Arguments are given in the order the task names them, or as name=value; write
          -- before one that starts with a dash. A task has the whole app: src/<project>.cr is compiled and loaded, its server is
          not started. Make one with azu generate task. Needs azu 1.38.0 or later in lib/azu.

          With --json the list is {v, tasks: [{name, description, arguments, needs}]}. Exit codes: 0 done, 1 the task failed or the
          app does not compile, 2 there is no such task or its arguments are wrong.
          HELP
      end

      def examples : Array(String)
        ["azu task", "azu task users:seed 10", "azu task users:seed count=10", "azu task --json"]
      end

      def execute : Result
        app = "./src/#{Utils.project_name}.cr"
        return error("#{app} does not exist") unless File.exists?(app)
        unless self.class.available?
          return error("This project's azu has no app tasks (#{MODULE} is missing, azu 1.38.0 has it): run `shards update azu`")
        end

        name = positional.first?
        code = ScratchFile.with("tmp_task_", script(app)) do |path|
          runner.call(["run", path, "--"] + (name ? positional : [json? ? "--json" : "--list"]), stdout)
        end
        case code
        when 0 then success
        when 2 then usage_error("azu task shows the tasks and their arguments")
        else        error(name ? "The task #{name} failed" : "The tasks could not be listed: the app does not compile")
        end
      end

      private def script(app : String) : String
        "require #{app.inspect}\nexit Azu::AppTasks.main(ARGV)\n"
      end
    end
  end
end
