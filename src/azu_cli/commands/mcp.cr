require "./base"
require "../mcp_bridge"

module AzuCLI::Commands
  # MCP protocol belongs to the independently released native azu-mcp binary.
  # This command never loads a project's .env before handing off stdio.
  class MCP < Base
    def initialize
      super("mcp", "Configure or run the native Azu Toolkit MCP server")
    end

    def machine_output? : Bool
      true
    end

    ACTIONS = %w[setup serve check approve approve-remote bridge]

    def declares_options? : Bool
      true
    end

    # The server speaks its own protocol on stdout.
    def supports_json? : Bool
      false
    end

    protected def usage_arguments : String
      "[setup [CONFIG] | serve | check | approve PLAN | approve-remote | bridge] [azu-mcp options]"
    end

    protected def help_notes : String
      "Install the native azu-mcp binary separately (AZU_MCP_BINARY names another path). Everything after the\n" \
      "action goes to it unchanged, for example `azu mcp serve --config CONFIG`. `setup` prints the editor\n" \
      "configuration; it does not overwrite editor settings."
    end

    def examples : Array(String)
      ["azu mcp setup", "azu mcp serve --config ~/.config/azu-mcp/config.yml", "azu mcp check --config CONFIG"]
    end

    # Only what comes before the action is the CLI's: the rest belongs to azu-mcp.
    def parse_args(args : Array(String))
      first = args.index { |arg| !arg.starts_with?("-") } || args.size
      super(args[0...first])
      @forwarded = args[first..]
    end

    @forwarded = [] of String

    def execute : Result
      if early = preflight
        return early
      end
      arguments = @forwarded.dup
      action = arguments.shift? || "serve"
      case action
      when "bridge"
        MCPBridge.run(arguments, stdout)
        success
      when "setup"
        binary = ENV["AZU_MCP_BINARY"]? || "azu-mcp"
        config = arguments.first? || File.join(Path.home.to_s, ".config/azu-mcp/config.yml")
        stdout.puts({mcpServers: {azu: {command: binary, args: ["serve", "--config", config]}}}.to_pretty_json)
        success
      when "serve", "check", "approve", "approve-remote"
        binary = ENV["AZU_MCP_BINARY"]? || "azu-mcp"
        status = Process.run(binary, [action] + arguments, input: STDIN, output: stdout, error: STDERR)
        status.success? ? success : Result.error("azu-mcp exited with #{status.exit_code}", status.exit_code)
      when "help"
        stdout.puts help_text
        success
      else
        usage_error("Unknown MCP action '#{action}'; use one of: #{ACTIONS.join(", ")}")
      end
    rescue ex
      Result.error(ex.message || "MCP failed")
    end
  end
end
