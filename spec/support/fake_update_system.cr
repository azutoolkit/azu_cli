# GitHub, tar, git and shards as an update sees them: a release is what `publish` put in it. `ran` is every program
# that was started.
class FakeUpdateSystem < AzuCLI::SelfUpdate::System
  alias Outcome = AzuCLI::SelfUpdate::Outcome

  property latest = "999.1.0"
  property tools = %w[curl tar git crystal shards]
  # What the new azu prints, and how it ends; "" and 126 for a binary of another system.
  property announces : String? = nil
  property starts = true
  # A curl failure that is not a 404, for the file of this name.
  property broken : String? = nil
  getter ran = [] of String
  getter files = {} of String => String # "<version>/<name>" => content

  ASSET = "azu-test-cpu.tar.gz"

  def publish(version : String, archive : String = "archive of #{version}", sum : String = Digest::SHA256.hexdigest(archive)) : Nil
    files["#{version}/#{ASSET}"] = archive
    files["#{version}/SHA256SUMS"] = "#{"0" * 64}  azu-other-cpu.tar.gz\n#{sum}  #{ASSET}\n"
  end

  def installed?(command : String) : Bool
    tools.includes?(command)
  end

  def run(command : String, args : Array(String), chdir : String? = nil, env : Process::Env = nil) : Outcome?
    ran << File.basename(command)
    return binary(command) if command.includes?(".azu-update-")
    return unless installed?(command)

    case command
    when "curl"   then curl(args)
    when "tar"    then unpack(args[args.index!("-C") + 1])
    when "git"    then clone(args)
    when "shards" then ok
    else               raise "unexpected program: #{command}"
    end
  end

  private def ok(output : String = "") : Outcome
    Outcome.new(0, output, "")
  end

  private def curl(args : Array(String)) : Outcome
    args.each_cons_pair { |flag, value| value.should eq("=https") if flag.starts_with?("--proto") }
    url = args.last
    return ok("https://github.com/azutoolkit/azu_cli/releases/tag/v#{latest}") if url.ends_with?("/releases/latest")

    name = url.partition("/releases/download/v")[2]
    return Outcome.new(56, "000", "curl: (56) connection reset") if broken == File.basename(name)
    content = files[name]? || return Outcome.new(22, "404", "curl: (22) The requested URL returned error: 404")
    File.write(args[args.index!("--output") + 1], content)
    ok("200")
  end

  private def unpack(directory : String) : Outcome
    File.write(File.join(directory, "azu"), "new azu")
    File.write(File.join(directory, "azu.1"), "new manual")
    ok
  end

  private def clone(args : Array(String)) : Outcome
    @source = args[args.index!("--branch") + 1].lchop('v')
    FileUtils.mkdir_p(File.join(args.last, "bin"))
    File.write(File.join(args.last, "bin", "azu"), "built azu")
    ok
  end

  @source : String?

  private def binary(path : String) : Outcome
    content = File.read(path)
    return Outcome.new(126, "", "cannot execute") unless starts || content == "built azu"
    ok("Azu CLI v#{announces || @source || latest}\nCrystal 1.22.3\n")
  end
end
