require "../../spec_helper"

describe AzuCLI::Commands::Help do
  it "lists every registered command, and only those" do
    command = AzuCLI::Commands::Help.new
    command.stdout = output = IO::Memory.new
    command.parse_args([] of String)
    command.execute
    help = output.to_s
    names = AzuCLI::CLI.new.command_names
    aliases = %w(g server s t help)

    (names - aliases).each { |name| help.should contain(name) }
    names.should_not contain("plugin")
    help.should_not contain("plugin <operation>")
  end

  it "links the documentation portal, not the retired GitBook site" do
    command = AzuCLI::Commands::Help.new
    command.stdout = output = IO::Memory.new
    command.parse_args([] of String)
    command.execute
    output.to_s.should contain("https://azutoolkit.org/docs/cli/")
    output.to_s.should_not contain("gitbook")
  end

  describe "#execute" do
    {
      [] of String  => "Usage: azu <command> [options] [arguments]",
      ["new"]       => "Usage: azu new <project-name> [options]",
      ["generate"]  => "Usage: azu generate <type> <name>",
      ["g"]         => "Usage: azu generate <type> <name>",
      ["db"]        => "Usage: azu db:<command> [options]",
      ["jobs"]      => "Usage: azu jobs:<command> [options]",
      ["session"]   => "Usage: azu session:<command> [options]",
      ["mcp"]       => "Usage: azu mcp",
      ["db:status"] => "Usage: azu db:status",
    }.each do |args, usage|
      it "azu help #{args.join(" ")} prints #{usage.inspect}" do
        command = AzuCLI::Commands::Help.new
        command.stdout = output = IO::Memory.new
        command.parse_args(args)

        command.execute.success?.should be_true
        output.to_s.should contain(usage)
      end
    end

    it "answers a command that does not exist with exit code 2 and no help" do
      command = AzuCLI::Commands::Help.new
      command.stdout = output = IO::Memory.new
      command.parse_args(["no-such-command"])

      result = command.execute
      result.exit_code.should eq(2)
      result.error.to_s.should contain("Unknown command: no-such-command")
      output.to_s.should be_empty
    end
  end
end
