require "./app_wiring"

module AzuCLI
  module Generate
    # `azu generate task users:seed count`: a task of the app (azu's `Azu::AppTasks`), started by name with `azu task`,
    # from the dashboard's Task Runner, or by the program `src/tasks.cr` where there is no compiler.
    #
    #   src/tasks/users/seed.cr
    #   spec/tasks/users/seed_spec.cr
    #   src/tasks.cr                    (once)
    class Task < AppFiles
      # The file an azu with app tasks installs.
      MODULE  = "app_tasks.cr"
      NAME    = /\A[a-z][a-z0-9_]*(?::[a-z][a-z0-9_]*)*\z/
      WORD    = /\A[a-z][a-z0-9_]*\z/
      LOADER  = "src/tasks"
      PROGRAM = "src/tasks.cr"

      getter name : String
      getter arguments : Array(String)

      def initialize(name : String, @arguments : Array(String), app_module : String)
        super(app_module)
        @name = name.split(':').map(&.underscore).join(':')
        raise ArgumentError.new("#{name.inspect} is not a task name: lower case words joined by colons, like users:seed") unless @name.matches?(NAME)
        @arguments.each do |argument|
          raise ArgumentError.new("#{argument.inspect} is not an argument name: lower case letters, digits and underscores, starting with a letter") unless argument.matches?(WORD)
        end
        raise ArgumentError.new("An argument is named twice: #{@arguments.join(", ")}") if @arguments.uniq.size != @arguments.size
      end

      def files : Hash(String, String)
        {"src/tasks/#{path}.cr" => source, "spec/tasks/#{path}_spec.cr" => spec_source}
      end

      # The task as it is started from the terminal.
      def call : String
        (["azu task #{name}"] + arguments.map { |argument| "[#{argument}]" }).join(' ')
      end

      protected def wire(wiring : AppWiring) : Nil
        if topia?(wiring.root)
          wiring.advice << "src/tasks has tasks made with Topia, which the app must not load: move them out, then add `require \"./tasks/**\"` at the end of the app file"
          return
        end
        wiring.require_last("tasks")
        app = wiring.main_file || return
        wiring.file(PROGRAM, <<-CRYSTAL)
          # Runs the app's tasks (src/tasks) without the azu command, for a server that has no compiler:
          #
          #   crystal build --release src/tasks.cr -o bin/tasks
          #   bin/tasks                 # lists them
          #   bin/tasks #{name}
          require "./#{File.basename(app, ".cr")}"

          exit Azu::AppTasks.main(ARGV)

          CRYSTAL
      end

      # Projects made before the app had tasks could have some of the Topia shard's in the same directory.
      private def topia?(root : String) : Bool
        Dir.glob(File.join(root, LOADER, "**", "*.cr")).any? { |file| File.read(file).includes?("Topia.") }
      end

      private def path : String
        name.tr(":", "/")
      end

      private def source : String
        String.build do |io|
          io << "module " << app_module << '\n'
          io << "  task " << name.inspect << ", " << title(name.tr(":", " ")).inspect
          io << ", args: " << arguments.inspect unless arguments.empty?
          io << " do |task|\n"
          io << "    # Everything of the app is here: models, services, mailers. What `task.puts` prints is shown where it runs.\n"
          if arguments.empty?
            io << "    task.puts " << "#{name}: nothing to do yet".inspect << '\n'
          else
            arguments.each { |argument| io << "    " << argument << " = task[" << argument.inspect << "]?\n" }
            values = arguments.map { |argument| "#{argument}=\#{#{argument}.inspect}" }.join(' ')
            io << "    task.puts \"" << name << ": nothing to do yet (" << values << ")\"\n"
          end
          io << "  end\nend\n"
        end
      end

      private def spec_source : String
        <<-CRYSTAL
          require "#{"../" * (name.count(':') + 1)}spec_helper"

          describe "the task #{name}" do
            it "runs" do
              output = IO::Memory.new
              Azu::App.default.tasks.run(#{name.inspect}, #{arguments.empty? ? "[] of String" : arguments.map { "1" }.inspect}, output)
              output.to_s.should contain #{name.inspect}
            end
          end

          CRYSTAL
      end
    end
  end
end
