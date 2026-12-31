module AzuCLI::Remote
  # The clipboard and the browser of the machine azu runs on, through its own programs. Where there is none, as on a server,
  # the texts are still on the terminal.
  class Desktop
    record Tool, copy : Array(String), paste : Array(String)

    MAC     = Tool.new(%w[pbcopy], %w[pbpaste])
    WAYLAND = Tool.new(%w[wl-copy], %w[wl-paste --no-newline])
    X11     = {Tool.new(%w[xclip -selection clipboard], %w[xclip -selection clipboard -o]), Tool.new(%w[xsel --clipboard --input], %w[xsel --clipboard --output])}
    WINDOWS = Tool.new(%w[clip.exe], %w[powershell.exe -NoProfile -Command Get-Clipboard])

    # More than any message with a request or an approval in it.
    MAX_TEXT = 65_536
    PATIENCE = 3.seconds

    @tool : Tool?
    @page : String?

    def initialize(@env : Hash(String, String) = ENV.to_h)
      @tool = tools.find { |tool| installed?(tool.copy[0]) && installed?(tool.paste[0]) }
    end

    def clipboard? : Bool
      !@tool.nil?
    end

    def copy(text : String) : Bool
      tool = @tool || return false
      # xclip and wl-copy stay to hand the text out, so they get no output of ours to hold open
      Process.run(tool.copy[0], tool.copy[1..], input: IO::Memory.new(text), output: Process::Redirect::Close, error: Process::Redirect::Close).success?
    rescue IO::Error
      false
    end

    # What is on the clipboard, when it is a text of a sensible size.
    def paste : String?
      tool = @tool || return
      process = Process.new(tool.paste[0], tool.paste[1..], output: Process::Redirect::Pipe, error: Process::Redirect::Close)
      process.output.as?(IO::FileDescriptor).try(&.read_timeout=(PATIENCE))
      text = IO::Memory.new
      IO.copy(process.output, text, MAX_TEXT + 1)
      text.to_s if text.size <= MAX_TEXT && text.to_s.valid_encoding?
    rescue IO::Error
      nil
    ensure
      process.try { |started| finish(started) }
    end

    # Shows *link* in the browser. Other people on this machine can read the arguments of a program, and the link lets in whoever
    # is first: it goes through a file only its owner can read.
    def open(link : String) : Bool
      command = opener || return false
      directory = File.tempname("azu-open")
      Dir.mkdir(directory, 0o700)
      @page = directory
      page = File.join(directory, "dashboard.html")
      File.write(page, %(<!DOCTYPE html><title>azu connect</title><meta name="referrer" content="no-referrer"><meta http-equiv="refresh" content="0;url=#{link}">), perm: 0o600)
      Process.run(command, [page], input: Process::Redirect::Close, output: Process::Redirect::Close, error: Process::Redirect::Close).success?
    rescue IO::Error
      false
    end

    # Deletes the page that led to the link, which works only once anyway.
    def close : Nil
      directory = @page || return
      @page = nil
      File.delete?(File.join(directory, "dashboard.html"))
      Dir.delete?(directory)
    rescue IO::Error
    end

    private def finish(process : Process) : Nil
      process.output.close
      process.terminate unless process.terminated?
      process.wait
    rescue RuntimeError | IO::Error
    end

    private def tools : Array(Tool)
      {% if flag?(:darwin) %}
        [MAC]
      {% else %}
        found = [] of Tool
        found << WAYLAND if @env["WAYLAND_DISPLAY"]?.presence
        found.concat(X11) if @env["DISPLAY"]?.presence
        found << WINDOWS if @env["WSL_DISTRO_NAME"]?.presence
        found
      {% end %}
    end

    private def opener : String?
      {% if flag?(:darwin) %}
        "open"
      {% else %}
        return "wslview" if @env["WSL_DISTRO_NAME"]?.presence && installed?("wslview")
        "xdg-open" if (@env["DISPLAY"]?.presence || @env["WAYLAND_DISPLAY"]?.presence) && installed?("xdg-open")
      {% end %}
    end

    private def installed?(program : String) : Bool
      !Process.find_executable(program, path: @env["PATH"]?).nil?
    end
  end
end
