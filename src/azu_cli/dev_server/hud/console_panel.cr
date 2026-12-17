require "../hud"

module AzuCLI
  module DevServer
    # The Console panel of the dashboard: its keys, the runs of the evaluator and how the transcript is drawn.
    class Hud < UI::Screen
      # ---- the console

      # Keys while the console has the keyboard: an editor where Enter runs finished code (like irb), Alt-Enter
      # starts a new line, ↑/↓ on the first/last line walk the history, Esc gives the keyboard back to the panels.
      private def console_key(key : Key) : UI::Action
        case key.code
        when .esc?
          evaluating? ? cancel_runs : (@console_focus = false)
        when .ctrl_c?
          evaluating? ? cancel_runs : editor.clear
          @history_index = nil
        when .enter?
          text = editor.text
          if UI::Editor.complete?(text)
            submit
          elsif !text.blank?
            editor.newline
          end
        when .alt_enter?      then editor.newline
        when .up?             then editor.first_row? ? recall(-1) : editor.up
        when .down?           then editor.last_row? ? recall(1) : editor.down
        when .left?           then editor.left
        when .right?          then editor.right
        when .home?, .ctrl_a? then editor.home
        when .end?, .ctrl_e?  then editor.end_of_line
        when .backspace?      then editor.backspace
        when .delete?         then editor.delete
        when .ctrl_k?         then editor.kill
        when .ctrl_u?         then editor.clear
        when .ctrl_l?
          transcript.reject! { |entry| !entry.status.running? }
          @scroll = 0
        when .ctrl_o?    then return interpreter_request
        when .page_up?   then @scroll += 5
        when .page_down? then @scroll = Math.max(0, @scroll - 5)
        when .tab?       then editor.insert("  ")
        when .paste?     then key.text.try { |text| editor.insert(text.gsub("\r\n", "\n").gsub('\r', '\n')) }
        when .char?      then key.char.try { |char| editor.insert(char) }
        end
        UI::Action::Redraw
      end

      # Walks the history: -1 is older, 1 is newer; past the newest is an empty editor.
      private def recall(step : Int32) : Nil
        entries = @history.entries
        return if entries.empty?
        index = (@history_index || entries.size) + step
        if index >= entries.size
          @history_index = nil
          editor.clear
        else
          position = index.clamp(0, entries.size - 1)
          @history_index = position
          editor.text = entries[position]
        end
      end

      private def submit : Nil
        code = editor.text.strip
        return if code.empty?
        @history.add(code)
        @history_index = nil
        editor.clear
        @scroll = 0
        @console_ids += 1
        case code
        when "exit", "quit"
          @console_focus = false
        when "clear"
          transcript.clear
        when "reload!"
          note(code, "every snippet compiles the app as it is now: there is nothing to reload")
        when "help"
          note(code, Hud::CONSOLE_HELP)
        when "declarations"
          note(code, prelude.empty? ? "nothing declared yet" : prelude.join("\n"))
        when "locals"
          note(code, kept.empty? ? "no locals kept yet: an assignment such as post = Post.first is" : kept.join("\n"))
        when "forget"
          note(code, "forgot #{kept.size} kept assignment#{kept.size == 1 ? "" : "s"} and #{prelude.size} declaration#{prelude.size == 1 ? "" : "s"}")
          kept.clear
          prelude.clear
        else
          transcript << Console::Entry.new(@console_ids, code, Console.declaration?(code))
          dispatch
        end
      end

      CONSOLE_HELP = "Crystal runs with the app loaded, like rails console: an expression answers => value.\n" \
                     "post = Post.first keeps post for the next snippets (the assignment runs again before each one; one that writes is not kept).\n" \
                     "def, class, module, ... are kept too. locals and declarations list them, forget drops them.\n" \
                     "Enter runs finished code, Alt-Enter adds a line, ↑/↓ history, Ctrl-L clears, Esc cancels a run or leaves.\n" \
                     "Snippets typed while one compiles wait and go together into the next compile (one compile, each its own => value).\n" \
                     "Ctrl-O opens crystal i with the app, when this Crystal has it; Crystal 1.22.1's interpreter cannot load azu or CQL yet. exit leaves."

      # An assignment that ran is kept (its locals carry over), unless running it again would write something.
      private def keep(entry : Console::Entry) : Nil
        return unless Console.assignment?(entry.code)
        names = entry.code[/\A\s*([a-z_]\w*(\s*,\s*[a-z_]\w*)*)/, 1].split(',').map(&.strip)
        if Console.writes?(entry.code)
          entry.kept = "#{names.join(", ")} not kept: running it again would write; use crystal i (Ctrl-O) for a live session"
        else
          kept << entry.code
          entry.kept = "#{names.join(", ")} kept for the next snippets"
        end
      end

      # Sends every waiting snippet in one compile, unless one is already running (they go with the next).
      private def dispatch : Nil
        return if @compiling
        waiting = transcript.select(&.status.queued?)
        return if waiting.empty?

        waiting.each(&.status=(Console::Entry::Status::Running))
        @compiling = true
        @console_progress = nil
        @compile_started = @clock.call
        @on_eval.call(waiting.map { |entry| Console::Snippet.new(entry.id, entry.code, entry.declaration?) }, prelude.dup, kept.dup, @value_width)
      end

      # Esc while snippets run or wait: the running compile is stopped, and the waiting ones are dropped with it.
      private def cancel_runs : Nil
        transcript.each do |entry|
          next unless entry.status.queued?
          entry.status = Console::Entry::Status::Fail
          entry.error = "cancelled"
        end
        if @compiling
          @cancel_requested = true
          @on_cancel_eval.call
        end
      end

      @cancel_requested = false
      # How wide a value may print: the transcript's width less the "=> ", as last drawn
      @value_width = 80

      # After the app's first build, compile it once for the console, so the first snippet is as quick as the next.
      private def prewarm : Nil
        return unless @warm.waiting?
        @warm = WarmUp::Running
        @compiling = true
        @compile_started = @clock.call
        @on_prewarm.call
      end

      private def finished(event : Events::ConsoleFinished) : Nil
        outcomes = Console.outcomes(event.exit_code, event.output, Console::SCRIPT, event.ranges, event.ids)
        event.ids.each do |id|
          entry = transcript.find { |candidate| candidate.id == id } || next
          outcome = outcomes[id]?
          if outcome.nil?
            entry.status = Console::Entry::Status::Queued # another snippet of the batch failed first: runs again
            next
          end
          entry.status = outcome.ok ? Console::Entry::Status::Ok : Console::Entry::Status::Fail
          entry.printed = outcome.printed
          entry.value = outcome.value
          entry.error = @cancel_requested && !outcome.ok ? "cancelled" : outcome.error
          entry.seconds = event.seconds
          prelude << entry.code if outcome.ok && entry.declaration?
          keep(entry) if outcome.ok && !entry.declaration?
        end
        if @cancel_requested # a cancelled batch is not run again
          transcript.each { |entry| (entry.status = Console::Entry::Status::Fail; entry.error = "cancelled") if entry.status.queued? && event.ids.includes?(entry.id) }
        end
        @cancel_requested = false
        @compiling = false
        @warm = WarmUp::Ready if @warm.waiting? || @warm.running?
        dispatch
      end

      private def note(code : String, text : String) : Nil
        entry = Console::Entry.new(@console_ids, code, false, Console::Entry::Status::Note)
        entry.printed = text.lines
        transcript << entry
      end

      private def interpreter_request : UI::Action
        case interpreter
        when true
          prelude = @prelude.dup
          @handoff_work = -> { @on_interpreter.call(prelude) }
          return UI::Action::Handoff
        when false
          @console_ids += 1
          note("crystal i", "This Crystal has no interpreter (crystal i --help says so): the official Docker images and Linux tarballs are built " \
                            "without it. Homebrew and the crystal-lang.org/install packages have it. Snippets here work without it.")
        else
          @console_ids += 1
          note("crystal i", "still checking whether this Crystal has the interpreter; try again in a moment")
        end
        UI::Action::Redraw
      end

      # ---- the console panel

      # dev, test, prod: the environment as the prompt shows it.
      private def short_environment : String
        {"development" => "dev", "production" => "prod"}[@environment]? || @environment
      end

      private def prompt : String
        "#{@project}(#{short_environment})> "
      end

      private def console_panel(frame : Frame, body : Rect) : Nil
        input_rows = Math.min(editor.lines.size, Math.max(1, body.h // 3))
        output, input = body.split_top(body.h - input_rows - 2)
        console_transcript(frame, output)
        console_input(frame, input)
      end

      private def console_transcript(frame : Frame, rect : Rect) : Nil
        g = frame.glyphs
        mode = case @warm
               in .running? then "warming up"
               in .failed?  then "app does not compile"
               in .ready?   then "ready"
               in .waiting? then "waits for the first build"
               end
        inner = frame.card(rect, "Console #{g.dot} #{@environment}", "#{kept.size} kept #{g.dot} #{prelude.size} declared #{g.dot} #{mode}")
        return if inner.empty?

        @value_width = Math.max(40, inner.w - 3)
        rows = console_rows(frame)
        visible = inner.h
        @scroll = @scroll.clamp(0, Math.max(0, rows.size - visible))
        start = Math.max(0, rows.size - visible - @scroll)
        rows[start, visible].each_with_index { |segs, index| frame.line(inner.x, inner.y + index, segs, inner.w) }
      end

      private def console_rows(frame : Frame) : Array(Array(Seg))
        g = frame.glyphs
        rows = [] of Array(Seg)
        if transcript.empty?
          rows << [Seg["Loading #{@environment} environment: the app is compiled with each snippet (#{Hud::CONSOLE_NOTE})", Token::Muted]]
          rows << [Seg["#{g.warn} warm-up failed: #{@warm_error}", Token::Amber]] if @warm.failed?
          rows << [Seg["#{Widgets.spinner(g, @clock.call)} warming up: compiling the app once so each snippet takes seconds, not twice as long", Token::Cyan]] if @warm.running?
          rows << [Seg["Try ", Token::Muted], Seg["#{module_name}::VERSION", Token::Cyan], Seg[" or a model query; ", Token::Muted], Seg["help", Token::Cyan], Seg[" lists what works", Token::Muted]]
          return rows
        end
        continuation = " " * (Width.of(prompt) - 5) + "...> "
        transcript.each do |entry|
          entry.code.lines.each_with_index do |line, index|
            rows << [Seg[index == 0 ? prompt : continuation, Token::Purple], Seg[line]]
          end
          entry.printed.each { |line| rows << [Seg[line, entry.status.note? ? Token::Muted : Token::Text]] }
          time = entry.seconds.try { |seconds| "  #{Widgets.duration(seconds)}" } || ""
          case entry.status
          when .queued?
            rows << [Seg["#{g.dot} waits: runs with the next compile", Token::Muted], Seg["  Esc cancels", Token::Faint]]
          when .running?
            rows << compile_row(g)
          when .ok?
            if entry.declaration?
              rows << [Seg["#{g.ok} declared: kept for the next snippets", Token::Green], Seg[time, Token::Faint]]
            else
              lines = (entry.value || "nil").split('\n')
              lines.each_with_index do |line, index|
                row = [Seg[index == 0 ? "=> " : "   ", Token::Muted]] + value_segs(line)
                row << Seg[time, Token::Faint] if index == lines.size - 1
                rows << row
              end
            end
            entry.kept.try { |kept_note| rows << [Seg["#{kept_note.includes?("not kept") ? g.warn : g.pointer} #{kept_note}", kept_note.includes?("not kept") ? Token::Amber : Token::Muted]] }
          when .fail?
            rows << [Seg["#{g.fail} #{entry.error}", Token::Red], Seg[time, Token::Faint]]
          end
        end
        rows
      end

      @module_name : String?

      private def module_name : String
        @module_name ||= (Utils.project_module_name rescue @project.camelcase)
      end

      VALUE_COLORS = {Console::Token::Plain => Token::Text, Console::Token::String => Token::Green, Console::Token::Ivar => Token::Muted,
                      Console::Token::Symbol => Token::Amber, Console::Token::Constant => Token::Blue, Console::Token::Number => Token::Purple,
                      Console::Token::Keyword => Token::Amber}

      # A line of a value, colored like irb: strings green, numbers purple, constants blue, @ivars muted.
      private def value_segs(line : String) : Array(Seg)
        Console.tokens(line).map { |(text, kind)| Seg[text, VALUE_COLORS[kind]] }
      end

      # "⠋ compiling [9/13] Codegen (bc+obj) ▰▰▰▰▱▱  6.2s"
      private def compile_row(g : Glyphs) : Array(Seg)
        elapsed = Widgets.duration((@clock.call - (@compile_started || @clock.call)).total_seconds)
        row = [Seg["#{Widgets.spinner(g, @clock.call)} ", Token::Cyan]]
        if progress = @console_progress
          full, empty = Widgets.meter(progress.fraction, 12, g.bar_full, g.bar_empty)
          row << Seg["#{progress.phase} ", Token::Cyan] << Seg[full, Token::Cyan] << Seg[empty, Token::Faint] << Seg[" #{progress.stage}", Token::Muted]
        else
          row << Seg["compiling with the app", Token::Cyan]
        end
        row << Seg["  #{elapsed}", Token::Faint] << Seg["  Esc cancels", Token::Faint]
      end

      CONSOLE_NOTE = "assignments and declarations carry over; help, exit"

      private def console_input(frame : Frame, rect : Rect) : Nil
        focus = console_focus?
        inner = frame.card(rect, focus ? "Input" : "Input #{frame.glyphs.dot} Enter to type", evaluating? ? "running" : nil, border: focus ? Token::Cyan : Token::Faint)
        return if inner.empty?

        first = Math.max(0, editor.row - inner.h + 1)
        continuation = " " * (Width.of(prompt) - 5) + "...> "
        editor.lines[first, inner.h].each_with_index do |line, index|
          row = first + index
          x = frame.text(inner.x, inner.y + index, row == 0 ? prompt : continuation, Token::Purple)
          frame.text(x, inner.y + index, line, Token::Text, max: inner.right - x)
          if focus && row == editor.row
            cursor_x = x + Width.of(line[0, editor.column])
            under = line[editor.column]?.try(&.to_s) || " "
            frame.text(cursor_x, inner.y + index, under, frame.style(Token::Text, Attr::Reverse)) if cursor_x < inner.right
          end
        end
      end
    end
  end
end
