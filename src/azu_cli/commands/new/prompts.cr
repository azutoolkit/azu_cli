require "../new"

module AzuCLI
  module Commands
    # What `azu new` asks: the wizard on a terminal, the line prompts without one, and the summary before it writes.
    class New < Base
      private def run_wizard : Bool
        wizard = NewWizard.new(self)
        terminal = ui.as(UI::Rich).terminal
        UI::Program.new(wizard.screen, terminal, UI::InlineRenderer.new(terminal.output, terminal.theme.color?)).run
        return false unless wizard.screen.outcome.confirmed?

        wizard.apply
        @wizard_ran = true
        true
      end

      private def interactive_configuration
        puts
        Logger.info("Please provide the following information:")
        puts

        # Project name (already set)
        Logger.step(1, 9, "Project name: #{@project_name}")

        # Module name
        if @module_name.empty?
          default_module = @project_name.split(/[-_]/).map(&.capitalize).join
          @module_name = prompt_with_default("Module name (PascalCase)", default_module)
        end
        Logger.step(2, 9, "Module name: #{@module_name}")

        # Author
        if @author.empty?
          default_author = get_git_config("user.name") || ""
          @author = prompt_with_default("Author name", default_author)
        end
        Logger.step(3, 9, "Author: #{@author}")

        # Email
        if @email.empty?
          default_email = get_git_config("user.email") || ""
          @email = prompt_with_default("Author email", default_email)
        end
        Logger.step(4, 9, "Email: #{@email}")

        # License
        @license = prompt_choice("License", ["MIT", "Apache-2.0", "GPL-3.0", "BSD-3-Clause", "ISC"], @license)
        Logger.step(5, 9, "License: #{@license}")

        # Project type
        @project_type = prompt_choice("Project type", PROJECT_TYPES, @project_type)
        Logger.step(6, 9, "Project type: #{@project_type}")

        # Database (a cli project has none)
        unless @project_type == "cli"
          @database = prompt_choice("Database adapter", ["postgresql", "mysql", "sqlite"], @database)
          Logger.step(7, 9, "Database: #{@database}")
        end

        # Test framework (the specs of an agentic project are written for `spec`)
        @test_framework = prompt_choice("Test framework", ["spec", "minitest"], @test_framework) unless agentic?

        # CI setup
        @ci_setup = prompt_choice("CI setup", AzuCLI::Generate::Project::CI_SETUPS, @ci_setup)

        # Boolean options
        @docker_support = prompt_boolean("Include Docker support?", @docker_support)
        @git_init = prompt_boolean("Initialize Git repository?", @git_init)
        @include_example = prompt_boolean("Include example #{get_example_description}?", @include_example)

        # Ask about background jobs (a cli project has none, an agentic one needs them)
        unless @project_type == "cli" || agentic?
          @include_joobq = prompt_boolean("Include JoobQ for background job processing?", @include_joobq)
        end

        Logger.step(8, 9, "Additional options configured")
        Logger.step(9, 9, "Configuration complete")
      end

      private def prompt_with_default(question : String, default : String) : String
        prompt_text = default.empty? ? "#{question}: " : "#{question} [#{default}]: "
        Logger.prompt(prompt_text)

        response = STDIN.gets
        return default if response.nil? || response.strip.empty?
        response.strip
      end

      private def prompt_choice(question : String, choices : Array(String), default : String) : String
        puts
        Logger.prompt("#{question}:")
        choices.each do |choice|
          marker = choice == default ? "●" : "○"
          puts "  #{marker} #{choice}"
        end

        print "Select (#{choices.join("/")}) [#{default}]: "
        response = STDIN.gets

        return default if response.nil? || response.strip.empty?

        selected = response.strip.downcase
        choice = choices.find(&.downcase.starts_with?(selected))
        choice || default
      end

      private def prompt_boolean(question : String, default : Bool) : Bool
        default_text = default ? "Y/n" : "y/N"
        Logger.prompt("#{question} (#{default_text}): ")

        response = STDIN.gets
        return default if response.nil? || response.strip.empty?

        response = response.strip.downcase
        case response
        when "y", "yes", "true", "1"
          true
        when "n", "no", "false", "0"
          false
        else
          default
        end
      end

      private def show_configuration_summary
        return if @wizard_ran # its review screen is the summary, and it stays on screen

        rows = [
          {"Project", "#{@project_name} · module #{@module_name}"},
          {"Author", "#{@author} <#{@email}>"},
          {"License", @license},
          {"Type", @project_type},
          {"Tests", @test_framework},
          {"CI", @ci_setup},
          {"Frontend", @frontend},
          {"Docker", @docker_support ? "yes" : "no"},
          {"Git", @git_init ? "init + first commit" : "no"},
          {"Example", @include_example ? "yes" : "no"},
        ]
        unless @project_type == "cli" # a cli project has no database and no jobs
          rows.insert(4, {"Database", @database})
          rows << {"Jobs", @include_joobq ? "JoobQ" : "none"}
        end
        ui.panel("Project", rows.map { |(label, value)| [UI::Seg[label.ljust(10), UI::Token::Muted], UI::Seg[value]] })
      end
    end
  end
end
