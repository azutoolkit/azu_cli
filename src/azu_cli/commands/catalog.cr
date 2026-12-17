require "./base"

module AzuCLI
  module Commands
    # `azu commands`: every command the CLI answers to, with its options, as text or as data.
    class Catalog < Base
      VERSION    = 1
      EXIT_CODES = {"0" => "success", "1" => "failure", "2" => "invalid usage: an unknown option, a bad value, or a confirmation nobody can answer"}

      record Entry, name : String, aliases : Array(String), description : String, options : Array(Option),
        json : Bool, examples : Array(String), usage : String do
        include JSON::Serializable
      end

      def initialize
        super("commands", "List every command with its options (--json: for scripts and agents)")
      end

      def native_json? : Bool
        true
      end

      def machine_output? : Bool
        true
      end

      FORMATS = %w[text markdown man]
      @format = "text"

      protected def options(parser : OptionParser) : Nil
        parser.on("--format FORMAT", "text (default), markdown (the block of CLI_REFERENCE.md) or man (docs/man/azu.1)") { |value| @format = value }
      end

      def execute : Result
        return usage_error("azu commands takes no arguments (got #{positional.join(" ")})") unless positional.empty?
        return usage_error("Unknown format '#{@format}': use #{FORMATS.join(", ")}") unless FORMATS.includes?(@format)
        return usage_error("--json and --format #{@format} cannot be combined") if json? && @format != "text"
        if @format != "text"
          stdout.print(@format == "man" ? Reference.man : Reference.markdown)
          return success
        end

        entries = Catalog.entries
        if json?
          stdout.puts({v: VERSION, cli: "azu", version: AzuCLI::VERSION, exit_codes: EXIT_CODES, commands: entries,
                       generators: Generate::GENERATOR_TYPES, generator_specs: GeneratorCatalog::SPECS,
                       field_types: Generate::SCAFFOLD_TYPES}.to_json)
        else
          width = entries.max_of(&.name.size)
          entries.each { |entry| stdout.puts "#{entry.name.ljust(width)}  #{entry.description}" }
        end
        success
      end

      # One entry per command class, in registration order; the other names it answers to are its aliases.
      def self.entries(registry : Hash(String, Base.class) = CLI.new.registry) : Array(Entry)
        registry.group_by { |_, command_class| command_class }.map do |command_class, names|
          command = command_class.new
          primary = names.find { |(name, _)| name == command.name } || names.first
          Entry.new(primary[0], names.map(&.[0]) - [primary[0]], command.description, command.declared_options,
            command.json_option?, command.examples, command.usage)
        end
      end

      protected def help_notes : String
        <<-HELP
          --json prints {"v", "cli", "version", "exit_codes", "commands": [{name, aliases, description,
          options: [{names, value, description}], json, examples, usage}], "generators", "field_types"}. `json` says whether
          the command accepts --json and then prints exactly one JSON document on stdout; logs go to stderr.

          Exit codes: 0 success, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu commands", "azu commands --json", "azu commands --format man > docs/man/azu.1"]
      end
    end
  end
end
