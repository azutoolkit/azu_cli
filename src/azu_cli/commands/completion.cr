require "./base"

module AzuCLI
  module Commands
    # Shell completion script generator
    class Completion < Base
      property shell : String? = nil

      SHELLS = %w[bash zsh fish]

      # Every name the CLI answers to: the registry itself, so a new command completes without a second list.
      def self.commands : Array(String)
        CLI.new.command_names
      end

      # Every type `azu generate` routes.
      def self.generators : Array(String)
        Generate::GENERATOR_TYPES
      end

      def initialize
        super("completion", "Print a shell completion script (bash, zsh, fish)")
      end

      def supports_json? : Bool
        false
      end

      protected def usage_arguments : String
        "[bash|zsh|fish]"
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("-s SHELL", "--shell SHELL", "bash, zsh or fish (default: from $SHELL)") { |value| @shell = value }
      end

      def help_text : String
        <<-HELP
          #{super}
          Install:
            eval "$(azu completion bash)"                               # in ~/.bashrc
            eval "$(azu completion zsh)"                                # in ~/.zshrc
            azu completion fish > ~/.config/fish/completions/azu.fish
          HELP
      end

      # Only the script goes to stdout: `eval "$(azu completion bash)"` runs every line of it.
      def execute : Result
        shell_type = (@shell || positional.first? || detect_shell).try(&.downcase)
        return usage_error("Could not detect the shell: name it, as in 'azu completion bash'") unless shell_type

        case shell_type
        when "bash" then stdout.puts generate_bash_completion
        when "zsh"  then stdout.puts generate_zsh_completion
        when "fish" then stdout.puts generate_fish_completion
        else             return usage_error("Unsupported shell: #{shell_type}. Supported: #{SHELLS.join(", ")}")
        end

        success
      end

      private def detect_shell : String?
        ENV["SHELL"]?.try do |shell|
          case shell
          when /bash/ then "bash"
          when /zsh/  then "zsh"
          when /fish/ then "fish"
          end
        end
      end

      private def generate_bash_completion : String
        <<-BASH
          # Azu CLI Bash Completion
          # Add to ~/.bashrc or ~/.bash_profile:
          # eval "$(azu completion bash)"

          _azu_completions() {
              local cur prev opts
              COMPREPLY=()
              cur="${COMP_WORDS[COMP_CWORD]}"
              prev="${COMP_WORDS[COMP_CWORD-1]}"

              # Top-level commands
              local commands="#{Completion.commands.join(" ")}"

              # Generator types
              local generators="#{Completion.generators.join(" ")}"

              case "${prev}" in
                  azu)
                      COMPREPLY=( $(compgen -W "${commands}" -- ${cur}) )
                      return 0
                      ;;
                  generate|g)
                      COMPREPLY=( $(compgen -W "${generators}" -- ${cur}) )
                      return 0
                      ;;
                  --shell|-s)
                      COMPREPLY=( $(compgen -W "bash zsh fish" -- ${cur}) )
                      return 0
                      ;;
                  --format|-f)
                      COMPREPLY=( $(compgen -W "yaml json table" -- ${cur}) )
                      return 0
                      ;;
                  --env|-e)
                      COMPREPLY=( $(compgen -W "development test production" -- ${cur}) )
                      return 0
                      ;;
                  --db)
                      COMPREPLY=( $(compgen -W "postgresql mysql sqlite" -- ${cur}) )
                      return 0
                      ;;
                  --type)
                      COMPREPLY=( $(compgen -W "web api cli agentic" -- ${cur}) )
                      return 0
                      ;;
                  *)
                      if [[ ${cur} == -* ]]; then
                          COMPREPLY=( $(compgen -W "--help --verbose --quiet --force" -- ${cur}) )
                      fi
                      return 0
                      ;;
              esac
          }

          complete -F _azu_completions azu
          BASH
      end

      private def generate_zsh_completion : String
        <<-ZSH
          #compdef azu
          # Azu CLI Zsh Completion
          # Add to ~/.zshrc:
          # eval "$(azu completion zsh)"

          _azu() {
              local -a commands generators

              commands=(
                  #{Completion.commands.map { |name| "'#{name}:#{command_description(name)}'" }.join("\n                ")}
              )

              generators=(
                  #{Completion.generators.map { |name| "'#{name}:Generate #{name}'" }.join("\n                ")}
              )

              _arguments -C \\
                  '1:command:->command' \\
                  '*::arg:->args'

              case $state in
                  command)
                      _describe 'command' commands
                      ;;
                  args)
                      case ${words[1]} in
                          generate|g)
                              _describe 'generator' generators
                              ;;
                          *)
                              _files
                              ;;
                      esac
                      ;;
              esac
          }

          compdef _azu azu
          ZSH
      end

      private def generate_fish_completion : String
        commands_str = Completion.commands.join("\n") do |name|
          "complete -c azu -n '__fish_use_subcommand' -a '#{name}' -d '#{command_description(name)}'"
        end

        generators_str = Completion.generators.join("\n") do |name|
          "complete -c azu -n '__fish_seen_subcommand_from generate g' -a '#{name}' -d 'Generate #{name}'"
        end

        <<-FISH
          # Azu CLI Fish Completion
          # Add to ~/.config/fish/completions/azu.fish

          # Disable file completion for azu
          complete -c azu -f

          # Commands
          #{commands_str}

          # Generators
          #{generators_str}

          # Common options
          complete -c azu -l help -s h -d 'Show help'
          complete -c azu -l verbose -d 'Verbose output'
          complete -c azu -l quiet -d 'Quiet mode'
          complete -c azu -l force -d 'Force operation'

          # New command options
          complete -c azu -n '__fish_seen_subcommand_from new' -l type -d 'Project type' -xa 'web api cli agentic'
          complete -c azu -n '__fish_seen_subcommand_from new' -l db -d 'Database' -xa 'postgresql mysql sqlite'
          complete -c azu -n '__fish_seen_subcommand_from new' -l no-git -d 'Skip git initialization'
          complete -c azu -n '__fish_seen_subcommand_from new' -l no-docker -d 'Skip docker support'
          complete -c azu -n '__fish_seen_subcommand_from new' -l yes -d 'Non-interactive mode'

          # Config command options

          # Completion command options
          complete -c azu -n '__fish_seen_subcommand_from completion' -l shell -s s -d 'Shell type' -xa 'bash zsh fish'
          FISH
      end

      private def command_description(cmd : String) : String
        case cmd
        when "new"                  then "Create a new project"
        when "init"                 then "Initialize in existing project"
        when "generate", "g"        then "Generate code components"
        when "undo"                 then "Revert the last generate"
        when "serve", "server", "s" then "Start development server"
        when "joobq"                then "Manage JoobQ queues, workflows and dead letters"
        when "dev"                  then "Run the app, rebuild and restart on changes"
        when "connect"              then "Look at production from this machine (read-only)"
        when "approve"              then "Approve that somebody looks at a production dashboard"
        when "routes"               then "List the routes"
        when "config"               then "Show the configuration of the application"
        when "console"              then "Open the Crystal interpreter with the app loaded"
        when "doctor"               then "Diagnose the environment"
        when "test", "t"            then "Run tests"
        when "help"                 then "Show help"
        when "version"              then "Show version"
        when "update"               then "Update the CLI to its latest release"
        when "db:create"            then "Create database"
        when "db:drop"              then "Drop database"
        when "db:migrate"           then "Run migrations"
        when "db:rollback"          then "Rollback migrations"
        when "db:seed"              then "Seed database"
        when "db:reset"             then "Reset database"
        when "db:status"            then "Show migration status"
        when "db:setup"             then "Setup database"
        when "jobs:worker"          then "Start job worker"
        when "jobs:status"          then "Show job status"
        when "jobs:clear"           then "Clear jobs"
        when "jobs:retry"           then "Retry failed jobs"
        when "jobs:ui"              then "Start jobs UI"
        when "jobs:dlq"             then "List dead-letter jobs"
        when "jobs:pause"           then "Pause a queue"
        when "jobs:resume"          then "Resume a queue"
        when "session:setup"        then "Setup sessions"
        when "session:clear"        then "Clear sessions"
        when "openapi:generate"     then "Generate from OpenAPI"
        when "openapi:export"       then "Export OpenAPI spec"
        when "completion"           then "Generate completions"
        else                             cmd
        end
      end
    end
  end
end
