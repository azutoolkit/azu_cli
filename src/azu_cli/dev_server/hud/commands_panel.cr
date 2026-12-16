require "../hud"

module AzuCLI
  module DevServer
    # The Commands and Config panels of the dashboard: the control plane's list, detail and output.
    class Hud < UI::Screen
      # ---- the control plane

      private def mark(frame : Frame, status : Control::Status) : {String, Token}
        g = frame.glyphs
        case status
        in .idle?    then {g.off, Token::Faint}
        in .queued?  then {g.dot, Token::Muted}
        in .running? then {Widgets.spinner(g, @clock.call), Token::Cyan}
        in .ok?      then {g.ok, Token::Green}
        in .warn?    then {g.warn, Token::Amber}
        in .fail?    then {g.fail, Token::Red}
        end
      end

      # One line on the overview: every command that has run, with its mark; what needs a look first.
      private def commands_strip(frame : Frame, rect : Rect) : Nil
        attention = @commands.count { |command| status(command.id).warn? || status(command.id).fail? }
        inner = frame.card(rect, "Commands", attention > 0 ? "#{attention} need a look · [2]" : "[2] details")
        return if inner.empty?

        segs = [] of Seg
        @commands.each do |command|
          next if status(command.id).idle?
          glyph, tone = mark(frame, status(command.id))
          segs << Seg[glyph, tone] << Seg[" #{command.id}", status(command.id).ok? ? Token::Muted : tone] << Seg["   "]
        end
        segs << Seg["starting the checks", Token::Muted] if segs.empty?
        frame.line(inner.x, inner.y, segs, inner.w)
      end

      private def commands_panel(frame : Frame, body : Rect) : Nil
        list_width = Math.min(64, Math.max(40, body.w // 2))
        list, detail = body.w >= 90 ? {Rect.new(body.x, body.y, list_width, body.h), Rect.new(body.x + list_width + 1, body.y, body.w - list_width - 1, body.h)} : body.split_top(@commands.size + 8)
        command_list(frame, list)
        command_detail(frame, detail) unless detail.h < 3
      end

      private def command_list(frame : Frame, rect : Rect) : Nil
        counts = {Control::Status::Ok, Control::Status::Warn, Control::Status::Fail}.map { |wanted| @commands.count { |command| status(command.id) == wanted } }
        g = frame.glyphs
        inner = frame.card(rect, "Commands", "#{counts[0]} #{g.ok}  #{counts[1]} #{g.warn}  #{counts[2]} #{g.fail}")
        return if inner.empty?

        # A row per group heading and per command; the list scrolls to keep the selected command in view
        rows = [] of String | Int32
        @commands.each_with_index do |command, index|
          rows << command.group if index == 0 || @commands[index - 1].group != command.group
          rows << index
        end
        selected_row = rows.index(@selected) || 0
        @list_top = @list_top.clamp(selected_row - inner.h + 1, selected_row)
        @list_top = @list_top.clamp(0, Math.max(0, rows.size - inner.h))
        rows[@list_top, inner.h].each_with_index do |row, offset|
          y = inner.y + offset
          if row.is_a?(String)
            frame.text(inner.x, y, row.upcase, Token::Faint)
            next
          end
          index = row
          command = @commands[index]
          selected = index == @selected
          glyph, tone = mark(frame, status(command.id))
          frame.text(inner.x, y, selected ? g.pointer : " ", Token::Cyan)
          frame.text(inner.x + 2, y, glyph, tone)
          frame.text(inner.x + 4, y, command.id, selected ? frame.style(Token::Cyan, Attr::Bold) : frame.style(Token::Text), max: 20)
          age = runs[command.id]?.try { |run| ago(run.at) } || ""
          age_x = inner.right - Width.of(age)
          summary = runs[command.id]?.try(&.summary) || (command.confirm ? "Enter, then y" : (command.triggers.none? ? "Enter runs it" : ""))
          summary = "queued" if status(command.id).queued?
          summary = "running" if status(command.id).running?
          frame.text(inner.x + 25, y, summary, status(command.id).ok? || status(command.id).idle? ? Token::Muted : tone, max: age_x - inner.x - 26)
          frame.text(age_x, y, age, Token::Faint)
        end
      end

      private def command_detail(frame : Frame, rect : Rect, command : Control::Command = @commands[@selected]) : Nil
        run = runs[command.id]?
        # The rows above the output, to know how many of its lines fit before drawing the card
        header = 1 + (@confirming ? 3 : 0) + (status(command.id).running? ? 1 : 0) + 1
        lines, @detail_scroll, range = Hud.window(run.try(&.output.reject(&.blank?)) || [] of String, rect.h - 2 - header, @detail_scroll, tail: true)
        badge = run.try { |done| "#{Widgets.duration(done.seconds)} · #{ago(done.at)} ago#{range.try { |text| " · #{text}" }}" }
        inner = frame.card(rect, command.line, badge)
        return if inner.empty?

        y = inner.y
        if pending = @confirming
          frame.text(inner.x, y, "#{frame.glyphs.warn} #{pending.line} changes #{pending.effect}", Token::Amber, max: inner.w)
          frame.text(inner.x + 2, y + 1, "press y to run it, any other key cancels", Token::Amber, max: inner.w - 2)
          y += 3
        end
        when_line = Hud.when_runs(command, test_watch?)
        frame.text(inner.x, y, when_line, Token::Faint, max: inner.w)
        y += 1
        if status(command.id).running?
          frame.text(inner.x, y, "#{Widgets.spinner(frame.glyphs, @clock.call)} running", Token::Cyan)
          y += 1
        end
        return unless run
        y += 1
        @page = Math.max(1, inner.bottom - y - 1)
        lines.each_with_index do |line, index|
          break if y + index >= inner.bottom
          tone = line.matches?(/\A(ok|✔)\b/) ? Token::Text : (line.matches?(/\A(warn|WARNING)/) ? Token::Amber : (line.matches?(/\A(fail|ERROR|FATAL)|error/i) ? Token::Red : Token::Text))
          frame.text(inner.x, y + index, line, tone, max: inner.w)
        end
      end

      # ---- the Config panel

      # `azu config`'s plain output read back: a section per heading line, a key and a value per indented line.
      def self.config_sections(output : String) : Array({String, Array({String, String})})
        sections = [] of {String, Array({String, String})}
        output.each_line do |line|
          if line.matches?(/\A[A-Z][A-Z0-9 _\/+-]*\z/)
            sections << {line.strip, [] of {String, String}}
          elsif (match = line.match(/\A  (\S.*?)(?:\s{2,}(.*))?\z/)) && (section = sections.last?)
            section[1] << {match[1], (match[2]? || "").strip}
          end
        end
        sections
      end

      # The app's configuration, as the last `azu config` read it (after each build and each .env or shard.yml change):
      # the sections one under the other, a key column and the values colored by what they say.
      private def config_panel(frame : Frame, body : Rect) : Nil
        g = frame.glyphs
        command = @commands.find(&.id.==("config"))
        run = runs["config"]?
        sections = run && !run.status.fail? ? Hud.config_sections(run.output.join('\n')) : [] of {String, Array({String, String})}
        width = sections.flat_map(&.[1]).max_of? { |(key, _)| Width.of(key) } || 0
        rows = [] of Array(Seg)
        sections.each_with_index do |(name, settings), index|
          rows << [] of Seg if index > 0
          rows << [Seg[name, Token::Purple, Attr::Bold]]
          settings.each { |(key, value)| rows << [Seg["  #{Width.pad(key, width)}  ", Token::Muted], Seg[value, Hud.config_tone(value)]] }
        end
        shown, @scrolls[Tab::Config], range = Hud.window(rows, body.h - 3, scroll(Tab::Config))
        state = case status("config")
                when .running? then "#{Widgets.spinner(g, @clock.call)} reading"
                when .queued?  then "queued"
                else                run.try { |done| "read #{ago(done.at)} ago" }
                end
        badge = [state, range].compact.join(" · ").presence
        inner = frame.card(body, "Config #{g.dot} #{@environment}", badge)
        return if inner.empty?
        @page = Math.max(1, inner.h - 2)

        y = inner.y
        if command.nil?
          frame.text(inner.x, y, "azu config is not in this dashboard's commands", Token::Muted, max: inner.w)
        elsif run.nil?
          frame.text(inner.x, y, status("config").idle? ? "azu config runs after the first build; Enter runs it now" : "#{Widgets.spinner(g, @clock.call)} compiling the app to read its configuration", Token::Muted, max: inner.w)
        elsif run.status.fail?
          frame.text(inner.x, y, "#{g.fail} #{run.summary}", Token::Red, max: inner.w)
          run.output.reject(&.blank?).last(Math.max(0, inner.h - 2)).each_with_index do |line, index|
            frame.text(inner.x, y + 2 + index, line, Token::Muted, max: inner.w)
          end
        elsif sections.empty?
          frame.text(inner.x, y, "azu config printed no settings", Token::Muted, max: inner.w)
        else
          frame.text(inner.x, y, "What the app runs with once its code and .env files are loaded; secrets show as set or not set", Token::Faint, max: inner.w)
          shown.each_with_index { |segs, index| frame.line(inner.x, y + 1 + index, segs, inner.w) }
        end
      end

      # A value's color: a missing setting amber, on/set green, off muted, numbers and sizes cyan, addresses blue.
      def self.config_tone(value : String) : Token
        case value
        when "not set"                                                                  then Token::Amber
        when "set", "true", "enabled", "on"                                             then Token::Green
        when "false", "disabled", "off", "none", "-", ""                                then Token::Muted
        when /\A[a-z][a-z0-9+.-]*:\/\//, /\A[\w.-]+:\d+\z/, /\A\d{1,3}(\.\d{1,3}){3}\z/ then Token::Blue
        when /\A-?\d+(\.\d+)?\s*(ms|s|m|h|b|kb|mb|gb|kib|mib|gib|%)?\z/i                then Token::Cyan
        else                                                                                 Token::Text
        end
      end

      # "runs at start and on config changes", for the detail card.
      def self.when_runs(command : Control::Command, test_watch : Bool) : String
        return "changes things: runs on Enter, after y" if command.confirm
        return "runs on Enter#{test_watch ? " and after each build (w)" : "; w runs it after each build"}" if command.id == "test"
        events = [] of String
        events << "at start" if command.triggers.start?
        events << "after each build" if command.triggers.build?
        events << "when src/db/migrations changes" if command.triggers.migrations?
        events << "when .env or shard.yml changes" if command.triggers.config?
        events.empty? ? "runs on Enter" : "runs #{events.join(", ")} and on Enter"
      end
    end
  end
end
