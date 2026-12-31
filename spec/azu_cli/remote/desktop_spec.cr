require "./dashboard_helpers"

private alias Desktop = AzuCLI::Remote::Desktop

# Programs that keep the clipboard in a file and the arguments they got in another.
private def with_programs(& : String, Hash(String, String) ->) : Nil
  directory = File.tempname("azu-spec-desktop")
  Dir.mkdir(directory)
  programs = {
    "xclip"    => %[case "$*" in *-o) cat "#{directory}/clipboard";; *) cat > "#{directory}/clipboard";; esac],
    "xdg-open" => %(echo "$@" > "#{directory}/arguments"; cp "$1" "#{directory}/page"; stat -c %a "$1" > "#{directory}/mode"),
  }
  programs.each { |name, body| File.write(File.join(directory, name), "#!/bin/sh\n#{body}\n", perm: 0o700) }
  yield directory, {"PATH" => "#{directory}:#{ENV["PATH"]}", "DISPLAY" => ":0"}
ensure
  directory.try { |path| FileUtils.rm_rf(path) }
end

describe AzuCLI::Remote::Desktop do
  {% unless flag?(:darwin) %}
    it "copies and pastes through the programs of the machine" do
      with_programs do |directory, env|
        ENV["PATH"], before = env["PATH"], ENV["PATH"]
        desktop = Desktop.new(env)
        desktop.clipboard?.should be_true
        desktop.copy("a text\n").should be_true
        desktop.paste.should eq "a text\n"
        File.write(File.join(directory, "clipboard"), "x" * (Desktop::MAX_TEXT + 1))
        desktop.paste.should be_nil
      ensure
        ENV["PATH"] = before
      end
    end

    it "opens a link without showing it to who lists the programs that run" do
      with_programs do |directory, env|
        ENV["PATH"], before = env["PATH"], ENV["PATH"]
        desktop = Desktop.new(env)
        desktop.open("http://azu-1.localhost:1/open/s3cr3t").should be_true
        arguments = File.read(File.join(directory, "arguments")).strip
        arguments.should_not contain "s3cr3t"
        File.read(File.join(directory, "mode")).strip.should eq "600"
        File.read(File.join(directory, "page")).should contain "url=http://azu-1.localhost:1/open/s3cr3t"
        desktop.close
        File.exists?(File.dirname(arguments)).should be_false
      ensure
        ENV["PATH"] = before
      end
    end

    it "does nothing on a machine without a screen" do
      desktop = Desktop.new({"PATH" => ENV["PATH"]})
      {desktop.clipboard?, desktop.copy("x"), desktop.paste, desktop.open("http://x")}.should eq({false, false, nil, false})
    end
  {% end %}
end
