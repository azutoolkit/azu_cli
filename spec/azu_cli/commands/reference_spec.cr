require "../../spec_helper"

private ROOT = File.expand_path("../../..", __DIR__)

describe AzuCLI::Commands::Reference do
  it "is what CLI_REFERENCE.md holds between its markers (run `make reference` after changing a command)" do
    document = File.read(File.join(ROOT, "CLI_REFERENCE.md"))
    merged = AzuCLI::Commands::Reference.merge(document)
    merged.should_not be_nil
    (merged == document).should be_true, "CLI_REFERENCE.md differs from the commands: run `make reference`"
  end

  it "is the committed man page" do
    committed = File.read(File.join(ROOT, "docs/man/azu.1"))
    (AzuCLI::Commands::Reference.man == committed).should be_true, "docs/man/azu.1 differs from the commands: run `make reference`"
  end

  it "lists every registered command once, with the options it declares" do
    markdown = AzuCLI::Commands::Reference.markdown
    AzuCLI::Commands::Catalog.entries.each do |entry|
      markdown.scan("### `#{entry.usage}`\n").size.should eq(1), entry.name
    end
    markdown.should contain("| `-s N, --steps N` |")
    markdown.should contain("| `scaffold <name> [attr:type] [--spark\\|--inertia\\|--direct-uploads]` |")
    markdown.should_not contain("| `--help` |")
  end

  it "puts a command it does not know under Other, so a new command still appears" do
    AzuCLI::Commands::Reference.group("db:migrate").should eq("Database")
    AzuCLI::Commands::Reference.group("brand:new").should eq("Other")
  end

  it "does not merge a document without the markers" do
    AzuCLI::Commands::Reference.merge("# no markers").should be_nil
  end

  it "escapes what roff would read as markup" do
    man = AzuCLI::Commands::Reference.man
    man.should contain("\\-\\-steps")
    man.lines.reject(&.starts_with?(".")).each { |line| line.should_not match(/(?<!\\)-/) }
  end

  it "holds no version and no date, so a release does not change it" do
    AzuCLI::Commands::Reference.man.should_not contain(AzuCLI::VERSION)
    AzuCLI::Commands::Reference.markdown.should_not contain(AzuCLI::VERSION)
  end
end
