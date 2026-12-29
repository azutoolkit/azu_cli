require "../spec_helper"

# A signal ends the process, so each case is a program of its own.
private def signalled(body : String, signal : Signal = Signal::TERM) : {Int32, String}
  dir = File.tempname("azu_termination")
  Dir.mkdir_p(dir)
  File.write(File.join(dir, "program.cr"), "require \"./#{Path[Dir.current, "src/azu_cli/scratch_file"].relative_to(File.realpath(dir))}\"\n#{body}")
  binary = File.join(dir, "program")
  Process.run("crystal", ["build", File.join(dir, "program.cr"), "-o", binary], error: STDERR).success?.should be_true
  process = Process.new(binary, output: Process::Redirect::Pipe, chdir: dir)
  process.output.gets.should eq "ready"
  process.signal(signal)
  output = process.output.gets_to_end
  status = process.wait
  {status.exit_code, output + Dir.children(dir).select(&.starts_with?(".scratch")).join}
ensure
  FileUtils.rm_rf(dir) if dir
end

describe AzuCLI::Termination do
  it "runs every registered cleanup, the newest first, whoever registered last" do
    code, output = signalled(<<-CRYSTAL)
      AzuCLI::Termination.with(-> { puts "outer" }) do
        spawn { AzuCLI::Termination.with(-> { puts "other fiber" }) { sleep } }
        Fiber.yield
        AzuCLI::ScratchFile.with(".scratch_", "x", Dir.current) do
          puts "ready"
          STDOUT.flush
          sleep
        end
      end
      CRYSTAL
    code.should eq(143)
    output.should eq("other fiber\nouter\n") # and no .scratch_ file left
  end

  it "stops the program ScratchFile.run started, and gives a long-running command its exit code" do
    code, output = signalled(<<-CRYSTAL, Signal::INT)
      AzuCLI::Termination.with(-> { }, exit_code: 0) do
        spawn { sleep 0.3.seconds; puts "ready"; STDOUT.flush }
        AzuCLI::ScratchFile.with(".scratch_", "x", Dir.current) do
          AzuCLI::ScratchFile.run("sh", ["-c", "trap 'echo stopped; exit' TERM; while :; do sleep 0.05; done"], output: STDOUT)
        end
      end
      CRYSTAL
    code.should eq(0)
    output.should eq("stopped\n")
  end
end
