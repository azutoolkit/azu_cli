require "../ui"
require "./telemetry"
require "./control"
require "./console"
require "./diagnostic_tabs"

module AzuCLI
  module DevServer
    # The `azu dev` dashboard: build, app, the CLI's commands (the control plane), requests, SQL, jobs and the app's
    # log, updated as events arrive.
    class Hud < UI::Screen
      include UI

      enum Tab
        Overview
        Commands
        Console
        Requests
        SQL
        Jobs
        Log
        Config
        Errors
      end

      enum State
        Starting
        Building
        Running
        Failed
        Stopped
      end

      LOG_LINES     = 500
      HISTORY_SIZE  =  60
      TELEMETRY_TTL = 5.seconds

      getter errors_tab = ErrorsTab.new
      getter sql_tab = SQLTab.new
      getter tab = Tab::Overview
      getter state = State::Starting
      getter port : String
      getter environment : String
      getter pid : Int64?
      getter rebuilds = 0
      getter crashes = 0
      getter restarts = 0
      getter log = Deque(Events::LogLine).new
      getter error : CompilerError?
      @progress : CompilerProgress?
      @build_started : Time::Instant?
      @last_build_seconds : Float64?
      @build_history = [] of Float64
      @changed = [] of String
      @app_started : Time::Instant?
      @session_started = Time.instant
      @rss : Int64?
      @cli_rss : Int64?
      @rss_history = [] of Float64
      @telemetry : JSON::Any?
      @telemetry_at : Time::Instant?
      @rps_history = [] of Float64
      @jobs : Events::JobsSample?
      @error_dismissed = false
      @exit_note : String?
      # The control plane: what each command last did, and which one the Commands panel shows
      getter runs = {} of String => Control::Run
      getter statuses = {} of String => Control::Status
      getter selected = 0
      getter confirming : Control::Command?
      getter? test_watch = false
      @kicked_off = false
      # The console: what is being typed, the transcript, the declarations kept for later snippets
      getter editor = UI::Editor.new
      getter transcript = [] of Console::Entry
      getter prelude = [] of String
      # Local assignments run again before each snippet, so their locals carry over
      getter kept = [] of String
      getter? console_focus = true
      getter interpreter : Bool?
      @console_ids = 0
      @history_index : Int32?
      @scroll = 0
      @handoff_work : Proc(Nil)?
      # Scrolling: the first row of the command list, the selected command's output (rows back from its end), and the
      # Log (rows back from the newest), Requests and SQL tabs (rows from the top)
      @list_top = 0
      @detail_scroll = 0
      @scrolls = {} of Tab => Int32
      @page = 10

      def initialize(@project : String, @port : String, @environment : String, @watching : String, @on_rebuild : Proc(Nil) = -> { }, @clock : Proc(Time::Instant) = -> { Time.instant }, @directory : String = Dir.current, @branch : String? = nil,
                     @commands : Array(Control::Command) = Control.catalog, @on_control : Proc(Control::Command, Nil) = ->(_command : Control::Command) { },
                     @history : Console::History = Console::History.new(nil),
                     @on_eval : Proc(Array(Console::Snippet), Array(String), Array(String), Int32, Nil) = ->(_snippets : Array(Console::Snippet), _prelude : Array(String), _kept : Array(String), _width : Int32) { },
                     @on_cancel_eval : Proc(Nil) = -> { },
                     @on_prewarm : Proc(Nil) = -> { },
                     @on_interpreter : Proc(Array(String), Nil) = ->(_prelude : Array(String)) { })
      end

      def handoff : Proc(Nil)?
        @handoff_work.tap { @handoff_work = nil }
      end

      def animating? : Bool
        state.building? || state.starting? || statuses.values.any?(&.busy?) || evaluating? || @warm.running?
      end

      def evaluating? : Bool
        transcript.any? { |entry| entry.status.running? || entry.status.queued? }
      end

      # The warm-up compile of the console, which starts after the app's first build.
      enum WarmUp
        Waiting
        Running
        Ready
        Failed
      end

      getter warm = WarmUp::Waiting
      @warm_error : String?
      # A compile (a batch or the warm-up) is running: snippets typed meanwhile wait for the next one
      @compiling = false
      @console_progress : CompilerProgress?
      @compile_started : Time::Instant?

      def commands : Array(Control::Command)
        @commands
      end

      # Stateful build/console/command components embedded in the workspace shell.
      # These entrypoints never draw or navigate the retired full-screen tab bar.
      def open_panel(panel : Tab) : Nil
        @confirming = nil
        @tab = panel
        @console_focus = true if panel.console?
      end

      def panel_key(panel : Tab, event : Key) : UI::Action
        @tab = panel
        return confirm(event) if @confirming
        case panel
        when .console?
          return console_key(event) if console_focus?
          return interpreter_request if event.char?('i') || event.code.ctrl_o?
          @console_focus = true if event.code.enter?
        when .commands?
          return commands_key(event) if !@commands.empty? && commands_key?(event)
        when .config?
          if event.code.enter? || event.char?('u')
            @commands.find(&.id.==("config")).try { |command| run(command) }
          elsif scroll_key?(event)
            return scroll_key(event)
          end
        when .log?
          return scroll_key(event) if scroll_key?(event)
        when .errors?
          errors_tab.key(event)
        else
          @on_rebuild.call if event.char?('r')
        end
        UI::Action::Redraw
      end

      def panel_view(frame : Frame, area : Rect, panel : Tab) : Nil
        case panel
        when .console? then console_panel(frame, area)
        when .commands?
          if @commands.empty?
            inner = frame.card(area, "Commands")
            frame.text(inner.x, inner.y, "No commands configured", max: inner.w)
          else
            commands_panel(frame, area)
          end
        when .config? then config_panel(frame, area)
        when .errors? then errors_tab.draw(frame, area)
        else
          top, rest = area.split_top(Math.min(5, area.h))
          if top.w >= 70
            left, right = top.columns(2, 1)
            build_card(frame, left)
            app_card(frame, right)
          else
            build_card(frame, top)
          end
          if state.failed?
            draw_error(frame, rest) unless rest.empty?
          else
            log_card(frame, rest, "Build / application output", full: true) unless rest.empty?
          end
        end
      end

      def reset_command_scroll : Nil
        @detail_scroll = 0
      end

      # Dedicated Develop destinations reuse the serialized control runner and its
      # bounded output. Rendering never starts a process.
      def command_output_key(id : String, event : Key) : UI::Action
        if event.code.enter? || event.char?('r')
          @commands.find(&.id.==(id)).try { |command| run(command) }
        elsif event.code.up? || event.char?('k')
          @detail_scroll += 1
        elsif event.code.down? || event.char?('j')
          @detail_scroll = Math.max(0, @detail_scroll - 1)
        elsif event.code.page_up?
          @detail_scroll += @page
        elsif event.code.page_down?
          @detail_scroll = Math.max(0, @detail_scroll - @page)
        elsif event.code.home?
          @detail_scroll = Int32::MAX // 2
        elsif event.code.end?
          @detail_scroll = 0
        end
        UI::Action::Redraw
      end

      def command_output_view(frame : Frame, area : Rect, id : String) : Nil
        if command = @commands.find(&.id.==(id))
          command_detail(frame, area, command)
        else
          inner = frame.card(area, id.capitalize)
          frame.text(inner.x, inner.y, "Command not configured for this workspace", Token::Muted, max: inner.w)
        end
      end

      def serve_view(frame : Frame, area : Rect) : Nil
        top, rest = area.split_top(Math.min(7, area.h))
        app_card(frame, top)
        if rest.h > 2
          frame.text(rest.x, rest.y, "Enter starts or rebuilds/restarts this development server", Token::Blue, max: rest.w)
          _, output = rest.split_top(1)
          log_card(frame, output, "Server output", full: true)
        end
      end

      def status(id : String) : Control::Status
        statuses[id]? || Control::Status::Idle
      end

      # Runs the commands that `trigger` concerns (one already queued or running is left as it is).
      def trigger(trigger : Control::Trigger) : Nil
        @commands.each { |command| run(command) if command.triggers.includes?(trigger) }
        @commands.find(&.id.==("test")).try { |command| run(command) } if trigger.build? && test_watch?
      end

      private def run(command : Control::Command) : Nil
        return if status(command.id).busy?
        statuses[command.id] = Control::Status::Queued
        @on_control.call(command)
      end

      def requests_served : Int64
        @telemetry.try(&.dig?("requests", "total")).try(&.as_i64?) || 0_i64
      end

      # azu dev · 12m41s · 7 rebuilds · 0 crashes · 2,184 requests
      def summary : String
        elapsed = Widgets.clock(@clock.call - @session_started)
        "azu dev · #{elapsed} · #{rebuilds} rebuild#{rebuilds == 1 ? "" : "s"} · #{crashes} crash#{crashes == 1 ? "" : "es"} · #{requests_served} requests"
      end

      def update(event : Event) : UI::Action
        unless @kicked_off
          @kicked_off = true
          trigger(Control::Trigger::Start)
        end
        case event
        when Key     then key(event)
        when Resize  then UI::Action::Redraw
        when Tick    then UI::Action::Redraw
        when Message then message(event)
        else              UI::Action::Continue
        end
      end

      private def key(key : Key) : UI::Action
        return console_key(key) if tab.console? && console_focus?
        return UI::Action::Quit if key.code.ctrl_c? || key.char?('q')
        if tab.console? && (key.code.enter? || key.char?('e'))
          @console_focus = true
          return UI::Action::Redraw
        end
        return interpreter_request if tab.console? && key.char?('i')

        if key.code.esc?
          return UI::Action::Continue if !failed_card? || tab.console?
          @error_dismissed = true
          return UI::Action::Redraw
        end
        return confirm(key) if @confirming
        if (char = key.char) && char.ascii_number? && (1..Tab.values.size).includes?(char.to_i)
          @tab = Tab.from_value(char.to_i - 1)
          @console_focus = true if tab.console?
          return UI::Action::Redraw
        end
        return UI::Action::Redraw if tab.errors? && errors_tab.key(key)
        return UI::Action::Redraw if tab.sql? && sql_tab.key(key)
        return commands_key(key) if tab.commands? && commands_key?(key)
        if tab.config? && (key.code.enter? || key.char?('u'))
          @commands.find(&.id.==("config")).try { |command| run(command) }
          return UI::Action::Redraw
        end
        return scroll_key(key) if Hud.scrollable?(tab) && scroll_key?(key)
        case key.char
        when 'r'
          @on_rebuild.call
          UI::Action::Continue
        when 'l'
          @tab = Tab::Log
          UI::Action::Redraw
        when 'c'
          @log.clear
          UI::Action::Redraw
        else
          UI::Action::Continue
        end
      end

      private def commands_key?(key : Key) : Bool
        key.code.up? || key.code.down? || key.code.enter? || key.code.page_up? || key.code.page_down? || {'j', 'k', 'a', 'w'}.includes?(key.char)
      end

      # The tabs whose card scrolls with ↑/↓, PgUp/PgDn and Home/End.
      def self.scrollable?(tab : Tab) : Bool
        tab.log? || tab.requests? || tab.sql? || tab.config?
      end

      # The Log keeps to its newest line until it is scrolled back.
      def self.tail?(tab : Tab) : Bool
        tab.log?
      end

      def scroll(tab : Tab) : Int32
        @scrolls[tab]? || 0
      end

      private def scroll_key?(key : Key) : Bool
        key.code.up? || key.code.down? || key.code.page_up? || key.code.page_down? || key.code.home? || key.code.end? || {'j', 'k', 'g', 'G'}.includes?(key.char)
      end

      # Moves the view: up shows older rows (back from the end on the Log, toward the top elsewhere).
      private def scroll_key(key : Key) : UI::Action
        up = if key.code.up? || key.char?('k')
               1
             elsif key.code.down? || key.char?('j')
               -1
             elsif key.code.page_up?
               @page
             elsif key.code.page_down?
               -@page
             elsif key.code.home? || key.char?('g')
               Int32::MAX // 2
             else
               -(Int32::MAX // 2)
             end
        offset = scroll(tab) + (Hud.tail?(tab) ? up : -up)
        @scrolls[tab] = offset.clamp(0, Int32::MAX // 2)
        UI::Action::Redraw
      end

      # The rows of a window `height` rows high, `offset` rows from the top (from the bottom when `tail`), the offset
      # kept inside the rows, and "21-40 of 80" when they do not all fit.
      def self.window(rows : Array(T), height : Int32, offset : Int32, tail : Bool = false) : {Array(T), Int32, String?} forall T
        height = Math.max(0, height)
        last = Math.max(0, rows.size - height)
        offset = offset.clamp(0, last)
        first = tail ? last - offset : offset
        shown = rows[first, height]
        badge = rows.size > height && height > 0 ? "#{first + 1}-#{first + shown.size} of #{rows.size}" : nil
        {shown, offset, badge}
      end

      # The Commands panel: move, run the selected command (after `y` when it changes something), run every check,
      # or re-run the tests after each build.
      private def commands_key(key : Key) : UI::Action
        if key.code.up? || key.char?('k')
          @selected = (@selected - 1) % @commands.size
          @detail_scroll = 0
        elsif key.code.down? || key.char?('j')
          @selected = (@selected + 1) % @commands.size
          @detail_scroll = 0
        elsif key.code.page_up?
          @detail_scroll += @page
        elsif key.code.page_down?
          @detail_scroll = Math.max(0, @detail_scroll - @page)
        elsif key.code.enter?
          command = @commands[@selected]
          command.confirm ? (@confirming = command) : run(command)
        elsif key.char?('a')
          @commands.each { |command| run(command) if command.check }
        elsif key.char?('w')
          @test_watch = !@test_watch
        end
        UI::Action::Redraw
      end

      private def confirm(key : Key) : UI::Action
        command = @confirming || return UI::Action::Continue
        @confirming = nil
        run(command) if key.char?('y') || key.char?('Y')
        UI::Action::Redraw
      end

      private def message(event : Message) : UI::Action
        case event
        when Events::ConsoleFinished
          finished(event)
        when Events::ConsoleProgress
          @console_progress = event.progress
        when Events::ConsoleWarm
          @warm = event.ok ? WarmUp::Ready : WarmUp::Failed
          @warm_error = event.error
          @compiling = false
          @console_progress = nil
          dispatch
        when Events::InterpreterProbe
          @interpreter = event.available
        when Events::ControlQueued
          statuses[event.id] = Control::Status::Queued unless status(event.id).running?
        when Events::ControlStarted
          statuses[event.id] = Control::Status::Running
        when Events::ControlFinished
          outcome, summary = Control.outcome(event.id, event.exit_code, event.output)
          statuses[event.id] = outcome
          @detail_scroll = 0 if @commands[@selected]?.try(&.id) == event.id
          runs[event.id] = Control::Run.new(outcome, summary, event.output.lines.map(&.rstrip), event.seconds, @clock.call)
          # A command that changed the database: db:status reads it again
          if @commands.find(&.id.==(event.id)).try { |command| command.confirm && command.effect == "the database" }
            @commands.find(&.id.==("db:status")).try { |status_command| run(status_command) }
          end
        when Events::BuildStarted
          @state = State::Building
          @build_started = @clock.call
          @progress = nil
          @changed = event.files unless event.files.empty?
        when Events::BuildLine
          if progress = CompilerProgress.parse(event.line)
            @progress = progress
          end
        when Events::BuildFinished
          @rebuilds += 1
          @last_build_seconds = event.seconds
          @progress = nil
          if event.success
            trigger(Control::Trigger::Build)
            prewarm
            @build_history = (@build_history << event.seconds).last(10)
            @error = nil
            @state = @pid ? State::Running : State::Starting
          else
            @error = CompilerError.parse(event.output)
            @error_dismissed = false
            @state = State::Failed
          end
        when Events::AppStarted
          @restarts += 1 if @pid || @app_started
          @pid = event.pid
          @app_started = @clock.call
          @exit_note = nil
          @state = State::Running unless state.failed?
        when Events::AppExited
          @crashes += 1
          @pid = nil
          @exit_note = event.description
          @state = State::Stopped unless state.failed?
        when Events::Changed
          @changed = event.files
          trigger(Control::Trigger::Migrations) if event.files.any?(&.includes?("db/migrations/"))
          trigger(Control::Trigger::Config) if event.files.any? { |file| Hud.config_file?(file) }
        when Events::LogLine
          @log << event
          @log.shift if @log.size > LOG_LINES
          @scrolls[Tab::Log] = scroll(Tab::Log) + 1 if scroll(Tab::Log) > 0
        when Events::RssSample
          @rss = event.app
          @cli_rss = event.cli
          event.app.try { |bytes| @rss_history = (@rss_history << bytes.to_f).last(HISTORY_SIZE) }
        when Events::JobsSample
          @jobs = event
        when Events::Telemetry
          return Action::Continue unless TelemetryServer.valid_snapshot?(event.data)
          errors_tab.update(event.data)
          sql_tab.update(event.data)
          @telemetry = event.data
          @telemetry_at = @clock.call
          rps = event.data.dig?("requests", "rps").try { |value| value.as_f? || value.as_i?.try(&.to_f) } || 0.0
          @rps_history = (@rps_history << rps).last(HISTORY_SIZE)
        end
        UI::Action::Redraw
      end

      # A file the configuration commands read: .env*, shard.yml/shard.lock, the CLI configuration.
      def self.config_file?(path : String) : Bool
        name = File.basename(path)
        name.starts_with?(".env") || name.in?("shard.yml", "shard.lock") || path.includes?("config/azu") || name.starts_with?(".azu")
      end

      private def failed_card? : Bool
        state.failed? && !@error_dismissed && !@error.nil?
      end

      # ---- drawing

      def view(frame : Frame) : Nil
        width, height = frame.width, frame.height
        title_bar(frame, width)
        tabs(frame, width)
        body = Rect.new(0, 2, width, height - 4)
        if failed_card? && !tab.console?
          draw_error(frame, body)
        else
          case tab
          in .overview? then overview(frame, body)
          in .commands? then commands_panel(frame, body)
          in .console?  then console_panel(frame, body)
          in .requests? then requests(frame, body, full: true)
          in .sql?      then sql_tab.draw(frame, body)
          in .jobs?     then jobs(frame, body)
          in .log?      then log_card(frame, body, "Log", full: true)
          in .config?   then config_panel(frame, body)
          in .errors?   then errors_tab.draw(frame, body)
          end
        end
        keys = if tab.console? && console_focus?
                 evaluating? ? [{"Enter", "Queue another"}, {"Esc", "Cancel the run"}] : [{"Enter", "Run"}, {"Alt-Enter", "New line"}, {"↑/↓", "History"}, {"Ctrl-L", "Clear"}, {"Ctrl-O", "crystal i"}, {"Esc", "Panels"}]
               elsif tab.console?
                 [{"Enter", "Type"}, {"i", "crystal i"}, {"1-#{Tab.values.size}", "Panels"}, {"q", "Quit"}]
               elsif failed_card?
                 [{"Esc", "Back to the dashboard"}, {"r", "Retry build"}, {"q", "Quit"}]
               elsif command = @confirming
                 [{"y", "Run #{command.line}"}, {"any key", "Cancel"}]
               elsif tab.commands?
                 [{"↑/↓", "Select"}, {"Enter", "Run"}, {"PgUp/PgDn", "Scroll output"}, {"a", "Run all checks"}, {"w", "Tests after builds: #{test_watch? ? "on" : "off"}"}, {"1-#{Tab.values.size}", "Panels"}, {"q", "Quit"}]
               elsif tab.config?
                 [{"↑/↓", "Scroll"}, {"PgUp/PgDn", "Page"}, {"Enter", "Read it again"}, {"1-#{Tab.values.size}", "Panels"}, {"r", "Rebuild"}, {"q", "Quit"}]
               elsif tab.sql? || tab.errors?
                 [{"Tab", "Pane"}, {"↑/↓", "Select/scroll"}, {"PgUp/PgDn", "Page"}, {"1-9", "Panels"}, {"q", "Quit"}]
               elsif Hud.scrollable?(tab)
                 [{"↑/↓", "Scroll"}, {"PgUp/PgDn", "Page"}, {"Home/End", Hud.tail?(tab) ? "Oldest/Newest" : "Top/Bottom"}, {"1-#{Tab.values.size}", "Panels"}, {"r", "Rebuild"}, {"c", "Clear log"}, {"q", "Quit"}]
               else
                 [{"1-#{Tab.values.size}", "Panels"}, {"r", "Rebuild"}, {"l", "Log"}, {"c", "Clear log"}, {"q", "Quit"}]
               end
        Widgets.key_bar(frame, 1, height - 2, keys, width - 2)
        status_line(frame, width, height - 1)
      end

      private def title_bar(frame : Frame, width : Int32) : Nil
        g = frame.glyphs
        spinner = animating? ? Widgets.spinner(g, @clock.call) : " "
        clock = "#{Time.local.to_s("%H:%M:%S")}  "
        clock_x = width - 2 - Width.of(clock)
        frame.text(clock_x, 0, clock, Token::Muted)
        frame.text(width - 2, 0, spinner, Token::Cyan)

        x = frame.gradient(1, 0, g.brand, Attr::Bold)
        mark, label, tone = case state
                            in .starting? then {g.busy, "starting", Token::Cyan}
                            in .building? then {g.busy, "building", Token::Cyan}
                            in .running?  then {g.on, "running", Token::Green}
                            in .failed?   then {g.fail, @pid ? "build failed · serving the previous build" : "build failed", Token::Red}
                            in .stopped?  then {g.off, "stopped", Token::Amber}
                            end
        segs = [Seg["  dev #{g.dot} ", Token::Muted], Seg[@project], Seg["    #{mark} #{label}", tone]]
        @pid.try { |pid| segs << Seg["   pid #{pid}", Token::Muted] }
        segs << Seg["   #{@port.to_i? ? ":" : nil}#{@port}", Token::Blue]
        segs << Seg["   #{@environment}", Token::Muted]
        frame.line(x, 0, segs, clock_x - x - 2)
      end

      # "[1] Overview   [2] Commands ...": the gaps narrow to fit the terminal.
      private def tabs(frame : Frame, width : Int32) : Nil
        labels = Tab.values.map_with_index { |entry, index| "[#{index + 1}] #{entry}" }
        if labels.sum(&.size) + labels.size > width - 2
          labels = Tab.values.map_with_index { |entry, index| "#{index + 1}:#{entry == tab ? entry.to_s : entry.to_s[0, 1]}" }
        end
        room = width - 2 - labels.sum { |label| Width.of(label) }
        gap = (room // Math.max(1, labels.size - 1)).clamp(1, 3)
        x = 1
        labels.each_with_index do |label, index|
          on = Tab.values[index] == tab
          x = frame.text(x, 1, label, on ? frame.style(Token::Cyan, Attr::Bold) : frame.style(Token::Muted))
          x += gap
        end
      end

      private def overview(frame : Frame, body : Rect) : Nil
        wide = body.w >= 90
        top, rest = body.split_top(5)
        if wide
          left, right = top.columns(2, 1)
          build_card(frame, left)
          app_card(frame, right)
        else
          top, rest = body.split_top(4)
          compact_card(frame, top)
        end
        if rest.h >= 12
          strip, rest = rest.split_top(3)
          commands_strip(frame, strip)
        end
        request_rows = Math.max(1, Math.min(5, (rest.h - 12) // 1))
        reqs, rest = rest.split_top(request_rows + 3)
        requests(frame, reqs)
        lower, rest = rest.split_top(Math.min(6, rest.h))
        if wide && !lower.empty?
          left, right = lower.columns(2, 1)
          sql(frame, left)
          jobs(frame, right)
        elsif !lower.empty?
          sql(frame, lower)
        end
        log_card(frame, rest, "Log") if rest.h >= 3
      end
    end
  end
end

require "./hud/*"
