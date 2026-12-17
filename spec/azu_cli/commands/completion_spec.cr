require "../../spec_helper"

private def completion(*args : String) : {AzuCLI::Commands::Result, String}
  output = IO::Memory.new
  command = AzuCLI::Commands::Completion.new
  command.stdout = output
  command.parse_args(args.to_a)
  result = command.preflight || command.execute
  {result, output.to_s}
end

describe AzuCLI::Commands::Completion do
  {"bash" => "complete -F _azu_completions azu", "zsh" => "#compdef azu", "fish" => "complete -c azu"}.each do |shell, marker|
    it "prints the #{shell} script, and nothing else, on stdout" do
      result, output = completion(shell)

      result.success?.should be_true
      result.message.should be_empty
      output.should contain(marker)
      output.should_not contain("[INFO")
    end
  end

  it "accepts --shell" do
    result, output = completion("--shell", "zsh")

    result.success?.should be_true
    output.should contain("#compdef azu")
  end

  it "refuses a shell it has no script for, with exit code 2 and an empty stdout" do
    result, output = completion("--shell", "powershell")

    result.exit_code.should eq(2)
    result.error.should contain("Unsupported shell")
    output.should be_empty
  end

  it "completes every registered command and every generator type" do
    _, output = completion("bash")

    AzuCLI::CLI.new.command_names.each { |name| output.should contain(name) }
    AzuCLI::Commands::Generate::GENERATOR_TYPES.each { |type| output.should contain(type) }
  end

  it "answers --help with the install lines and no script" do
    result, output = completion("--help")

    result.success?.should be_true
    output.should contain("Usage: azu completion [bash|zsh|fish]")
    output.should contain(%(eval "$(azu completion bash)"))
    output.should_not contain("_azu_completions()")
  end
end
