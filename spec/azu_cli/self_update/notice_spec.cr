require "../../spec_helper"

private class NoticeRun
  getter output = IO::Memory.new
  getter asked = 0

  def initialize(@dir : String)
  end

  def path : String
    File.join(@dir, "latest-release")
  end

  def known(version : String, age : Time::Span = 1.hour) : Nil
    File.write(path, "https://github.com/azutoolkit/azu_cli/releases/tag/v#{version}")
    File.utime(Time.utc - age, Time.utc - age, path)
  end

  def show(command = "routes", args = [] of String, env = {} of String => String, terminal = true) : String
    AzuCLI::SelfUpdate::Notice.new(path, env, terminal, output, "0.1.84", ->(_path : String) { @asked += 1; nil }).show(command, args)
    output.to_s
  end
end

private def with_notice(&)
  dir = File.tempname("azu_notice")
  Dir.mkdir(dir)
  yield NoticeRun.new(dir)
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::SelfUpdate::Notice do
  it "names a newer release and the command that installs it, without asking again within a day" do
    with_notice do |run|
      run.known("0.1.90")
      run.show.should eq("azu 0.1.90 is available (you have 0.1.84). Run: azu update\n")
      run.asked.should eq(0)
    end
  end

  it "says nothing when the installed one is as new" do
    with_notice do |run|
      run.known("0.1.84")
      run.show.should be_empty
    end
  end

  it "asks when it never did, and once the answer is a day old" do
    with_notice do |run|
      run.show.should be_empty
      run.asked.should eq(1)
      run.known("0.1.84", 25.hours)
      run.show
      run.asked.should eq(2)
    end
  end

  it "says nothing about an answer that is not a release" do
    with_notice do |run|
      File.write(run.path, "https://github.com/azutoolkit/azu_cli/releases/latest")
      run.show.should be_empty
    end
  end

  {% for name in %w[AZU_NO_UPDATE_CHECK CI AZU_QUIET AZU_CONTROL AZU_GENERATE_SHADOW] %}
    it "neither speaks nor asks with {{name.id}} set" do
      with_notice do |run|
        run.known("0.1.90", 25.hours)
        run.show(env: { {{name}} => "1" }).should be_empty
        run.asked.should eq(0)
      end
    end
  {% end %}

  it "neither speaks nor asks when the output is for a program" do
    with_notice do |run|
      run.known("0.1.90", 25.hours)
      run.show(terminal: false)
      run.show(args: ["--json"])
      run.show(args: ["--ui", "json"])
      run.show(args: ["--ui=plain"])
      run.show(env: {"AZU_UI" => "json"})
      %w[update mcp completion].each { |command| run.show(command) }
      run.output.to_s.should be_empty
      run.asked.should eq(0)
      run.show(args: ["--ui", "rich"], env: {"AZU_UI" => "json"}).should_not be_empty # the flag wins
    end
  end
end
