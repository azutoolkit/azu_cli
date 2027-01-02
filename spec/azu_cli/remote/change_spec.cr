require "./dashboard_helpers"

private def rows(text : String, width = 20) : Array(String)
  AzuCLI::Remote::Documents.rows(text, width)
end

describe "the rows of a change" do
  it "shows plain text as it is" do
    rows("ada@example.com").should eq ["ada@example.com"]
    rows("one two").should eq ["one two"]
    rows("").should eq [""]
  end

  it "never takes more columns than there are" do
    rows("x" * 50).map(&.size).should eq [20, 20, 10]
    rows("漢" * 25).map(&.size).should eq [10, 10, 5]
    rows("x" * 19 + "漢").should eq ["x" * 19, "漢"]
  end

  it "writes out what could look like a row of its own" do
    rows("ada" + " " * 6 + "role", 100).should eq ["ada " + "\\u{20}" * 5 + "role"]
    rows(" a ", 100).should eq ["\\u{20}a\\u{20}"]
    rows("a\nb").should eq ["a\\n", "b"]
    rows("a\n").should eq ["a\\n"]
    rows("a\\nb").should eq ["a\\\\nb"]
    rows("\e[2J\r\u{202E}\u{200B}", 100).should eq ["\\u{1b}[2J\\u{d}\\u{202e}\\u{200b}"]
  end
end

describe AzuCLI::Remote::Answers do
  it "reads line after line, and gives up in time" do
    reader, writer = IO.pipe
    answers = AzuCLI::Remote::Answers.new(reader)
    answers.next("", 10.milliseconds).should be_nil
    # it came too late for that question, and is no answer to the next
    writer.puts "y"
    sleep 20.milliseconds
    answers.next("", 50.milliseconds).should be_nil
    writer.puts "n"
    answers.line(1.second) { true }.should eq "n"
    writer.close
    answers.line(1.second) { true }.should be_nil
  end
end
