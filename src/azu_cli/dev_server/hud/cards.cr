require "../hud"

module AzuCLI
  module DevServer
    # The cards of the dashboard's overview (build, app, requests, SQL, jobs, log), the error view and the status line.
    class Hud < UI::Screen
      private def ago(at : Time::Instant) : String
        seconds = (@clock.call - at).total_seconds
        seconds < 60 ? "#{seconds.to_i}s" : (seconds < 3600 ? "#{(seconds / 60).to_i}m" : "#{(seconds / 3600).to_i}h")
      end

      private def build_card(frame : Frame, rect : Rect) : Nil
        g = frame.glyphs
        forecast = @build_history.empty? ? nil : "next ~#{Widgets.duration(@build_history.sum / @build_history.size)}"
        inner = frame.card(rect, "Build", forecast)
        return if inner.empty?

        case state
        when .building?
          elapsed = Widgets.duration((@clock.call - (@build_started || @clock.call)).total_seconds)
          x = frame.text(inner.x, inner.y, "#{Widgets.spinner(g, @clock.call)} building", Token::Cyan)
          frame.text(x, inner.y, " · #{elapsed}", Token::Muted)
          if progress = @progress
            full, empty = Widgets.meter(progress.fraction, Math.min(30, inner.w - 22), g.bar_full, g.bar_empty)
            x = frame.gradient(inner.x, inner.y + 1, full)
            x = frame.text(x, inner.y + 1, empty, Token::Faint)
            frame.text(x + 1, inner.y + 1, progress.stage, Token::Muted, max: inner.right - x - 1)
          else
            frame.text(inner.x, inner.y + 1, "shards build", Token::Muted)
          end
        when .failed?
          seconds = @last_build_seconds.try { |value| " after #{Widgets.duration(value)}" } || ""
          frame.text(inner.x, inner.y, "#{g.fail} failed#{seconds}", Token::Red)
          @error.try { |error| frame.text(inner.x, inner.y + 1, error.message, Token::Muted, max: inner.w) }
        else
          if seconds = @last_build_seconds
            x = frame.text(inner.x, inner.y, "#{g.ok} built in ", Token::Green)
            frame.text(x, inner.y, Widgets.duration(seconds), Token::Cyan)
          else
            frame.text(inner.x, inner.y, "#{g.busy} first build", Token::Muted)
          end
          unless @build_history.empty?
            x = frame.text(inner.x, inner.y + 1, "history ", Token::Muted)
            frame.gradient(x, inner.y + 1, Widgets.sparkline(@build_history, 10, g))
          end
        end
        unless @changed.empty?
          names = @changed.first(2).join(", ") + (@changed.size > 2 ? " +#{@changed.size - 2}" : "")
          frame.text(inner.x, inner.y + 2, names, Token::Blue, max: inner.w)
        end
      end

      private def app_card(frame : Frame, rect : Rect) : Nil
        inner = frame.card(rect, "App")
        return if inner.empty?

        uptime = @app_started.try { |started| @pid ? Widgets.clock(@clock.call - started) : nil } || "--:--:--"
        frame.line(inner.x, inner.y, [Seg["uptime ", Token::Muted], Seg[uptime], Seg["  restarts ", Token::Muted], Seg[restarts.to_s],
                                      Seg["  crashes ", Token::Muted], Seg[crashes.to_s, crashes > 0 ? Token::Red : Token::Green]], inner.w)
        if rss = @rss
          x = frame.line(inner.x, inner.y + 1, [Seg["RSS ", Token::Muted], Seg[Widgets.bytes(rss), Token::Cyan], Seg["  "]], inner.w)
          frame.gradient(x, inner.y + 1, Widgets.sparkline(@rss_history, Math.max(0, inner.right - x), frame.glyphs))
        else
          frame.text(inner.x, inner.y + 1, "RSS —", Token::Muted)
        end
        if note = @exit_note
          frame.text(inner.x, inner.y + 2, "The app #{note}; save a change to start it again", Token::Amber, max: inner.w)
        else
          heap = @telemetry.try(&.dig?("runtime", "heap_bytes")).try(&.as_i64?)
          frame.line(inner.x, inner.y + 2, [Seg["templates ", Token::Muted], Seg["hot reload"], Seg[heap ? "  GC heap " : "", Token::Muted], Seg[heap ? Widgets.bytes(heap) : ""]], inner.w)
        end
      end

      # Build and App in one card, for narrow terminals.
      private def compact_card(frame : Frame, rect : Rect) : Nil
        inner = frame.card(rect, "Build · App")
        return if inner.empty?
        g = frame.glyphs
        build = case state
                when .building? then Seg["#{Widgets.spinner(g, @clock.call)} building", Token::Cyan]
                when .failed?   then Seg["#{g.fail} build failed", Token::Red]
                else                 Seg["#{g.ok} #{@last_build_seconds.try { |value| Widgets.duration(value) } || "built"}", Token::Green]
                end
        frame.line(inner.x, inner.y, [build, Seg["   RSS ", Token::Muted], Seg[@rss.try { |rss| Widgets.bytes(rss) } || "—", Token::Cyan]], inner.w)
        frame.line(inner.x, inner.y + 1, [Seg["restarts ", Token::Muted], Seg[restarts.to_s], Seg["   crashes ", Token::Muted], Seg[crashes.to_s, crashes > 0 ? Token::Red : Token::Green]], inner.w)
      end

      private def telemetry_fresh? : Bool
        at = @telemetry_at
        !at.nil? && @clock.call - at < TELEMETRY_TTL
      end

      private def waiting_for_telemetry(frame : Frame, inner : Rect) : Nil
        message = @telemetry_at ? "No telemetry for #{TELEMETRY_TTL.total_seconds.to_i}s: is the app running?" : "Waiting for telemetry from the app"
        frame.text(inner.x, inner.y, message, Token::Muted, max: inner.w)
        frame.text(inner.x, inner.y + 1, "needs azu with AZU_TELEMETRY_SOCKET support, require \"azu/dev\" and PERFORMANCE_MONITORING=true", Token::Faint, max: inner.w) if inner.h > 1
      end

      private def requests(frame : Frame, rect : Rect, full : Bool = false) : Nil
        data = @telemetry.try(&.["requests"]?)
        recent = data.try(&.["recent"]?).try(&.as_a?) || [] of JSON::Any
        rows, offset, range = Hud.window(recent, rect.h - 3, full ? scroll(Tab::Requests) : 0)
        @scrolls[Tab::Requests] = offset if full
        badge = data.try(&.["total"]?).try { |total| "#{total} total#{range.try { |text| " · #{text}" }}" }
        inner = frame.card(rect, "Requests", badge)
        return if inner.empty?
        @page = Math.max(1, inner.h - 2) if full
        return waiting_for_telemetry(frame, inner) unless data && @telemetry_at

        stats = [Seg[number(data["rps"]?, 1), Token::Cyan], Seg[" req/s   ", Token::Muted],
                 Seg["p50 ", Token::Muted], Seg["#{number(data["p50_ms"]?, 1)} ms   "],
                 Seg["p95 ", Token::Muted], Seg["#{number(data["p95_ms"]?, 1)} ms   "],
                 Seg["4xx ", Token::Muted], Seg[number(data["errors_4xx"]?, 0), Token::Amber],
                 Seg["   5xx ", Token::Muted], Seg[number(data["errors_5xx"]?, 0), positive?(data["errors_5xx"]?) ? Token::Red : Token::Green]]
        x = frame.line(inner.x, inner.y, stats, inner.w)
        spark = Widgets.sparkline(@rps_history, Math.max(0, inner.right - x - 3), frame.glyphs)
        frame.gradient(inner.right - Width.of(spark), inner.y, spark) unless spark.empty?
        rows.first(inner.h - 1).each_with_index do |row, index|
          y = inner.y + 1 + index
          method = row["method"]?.try(&.as_s?) || "?"
          status = row["status"]?.try(&.as_i?) || 0
          frame.line(inner.x, y, [Seg[(row["at"]?.try(&.as_s?) || "").ljust(10), Token::Muted],
                                  Seg[method.ljust(7), method_color(method)],
                                  Seg[Width.pad(row["path"]?.try(&.as_s?) || "", full ? 36 : 24) + " "],
                                  Seg[status.to_s.ljust(5), status_color(status)],
                                  Seg["#{number(row["ms"]?, 1)} ms".ljust(10)],
                                  Seg[row["endpoint"]?.try(&.as_s?) || "", Token::Muted]], inner.w)
        end
      end

      private def sql(frame : Frame, rect : Rect, full : Bool = false) : Nil
        data = @telemetry.try(&.["sql"]?)
        pool = data.try(&.["pool"]?)
        rows, offset, range = Hud.window(data ? sql_rows(frame.glyphs, data, full) : [] of {Int32, Array(Seg)}, rect.h - 3, full ? scroll(Tab::SQL) : 0)
        @scrolls[Tab::SQL] = offset if full
        badge = [pool.try { |value| value.raw.nil? ? nil : "pool #{number(value["in_flight"]?, 0)}/#{number(value["max"]?, 0)}" }, range].compact.join(" · ").presence
        inner = frame.card(rect, "SQL", badge)
        return if inner.empty?
        @page = Math.max(1, inner.h - 2) if full
        return waiting_for_telemetry(frame, inner) unless data && @telemetry_at

        frame.line(inner.x, inner.y, [Seg[number(data["total"]?, 0), Token::Cyan], Seg[" q   avg ", Token::Muted], Seg["#{number(data["avg_ms"]?, 1)} ms"],
                                      Seg["   slow ", Token::Muted], Seg[number(data["slow"]?, 0), positive?(data["slow"]?) ? Token::Amber : Token::Text]], inner.w)
        rows.each_with_index do |(indent, segs), index|
          break if inner.y + 1 + index >= inner.bottom
          frame.line(inner.x + indent, inner.y + 1 + index, segs, inner.w - indent)
        end
      end

      # The N+1 alerts (with where they come from, and the suggestion on the SQL tab) and the slowest queries, a row
      # each with its indent.
      private def sql_rows(g : Glyphs, data : JSON::Any, full : Bool) : Array({Int32, Array(Seg)})
        rows = [] of {Int32, Array(Seg)}
        (data["n_plus_one"]?.try(&.as_a?) || [] of JSON::Any).each do |alert|
          rows << {0, [Seg["#{g.warn} N+1 ×#{number(alert["count"]?, 0)}  ", Token::Amber], Seg[alert["sql"]?.try(&.as_s?) || "", Token::Amber]]}
          where = [alert["endpoint"]?.try(&.as_s?), alert["caller"]?.try(&.as_s?)].compact.join("  ")
          rows << {2, [Seg[where, Token::Blue]]} unless where.empty?
          if full && (suggestion = alert["suggestion"]?.try(&.as_s?))
            rows << {2, [Seg[suggestion, Token::Muted]]}
          end
        end
        (data["slowest"]?.try(&.as_a?) || [] of JSON::Any).each do |query|
          ms = query["ms"]?
          rows << {0, [Seg["#{number(ms, 1)} ms".rjust(9) + "  ", (ms.try(&.as_f?) || 0.0) >= 100 ? Token::Amber : Token::Muted],
                       Seg[query["sql"]?.try(&.as_s?) || ""]]}
        end
        rows
      end

      private def jobs(frame : Frame, rect : Rect) : Nil
        sample = @jobs
        inner = frame.card(rect, "Workers · JoobQ")
        return if inner.empty?
        unless sample
          frame.text(inner.x, inner.y, "No config/jobs.yml in this project", Token::Muted, max: inner.w)
          return
        end
        if error = sample.error
          frame.text(inner.x, inner.y, "#{frame.glyphs.warn} #{error}", Token::Amber, max: inner.w)
          return
        end
        g = frame.glyphs
        sample.queues.first(inner.h).each_with_index do |queue, index|
          y = inner.y + index
          load = queue.pending + queue.processing
          fraction = load == 0 ? 0.0 : Math.min(1.0, Math.log10(load + 1) / 3)
          full, empty = Widgets.meter(fraction, 10, g.meter_full, g.meter_empty)
          frame.line(inner.x, y, [Seg[queue.name.ljust(12)], Seg[full, Token::Cyan], Seg[empty, Token::Faint],
                                  Seg["  pending ", Token::Muted], Seg[queue.pending.to_s],
                                  Seg["  busy ", Token::Muted], Seg[queue.processing.to_s, Token::Cyan],
                                  Seg["  failed ", Token::Muted], Seg[queue.failed.to_s, queue.failed > 0 ? Token::Red : Token::Green]], inner.w)
        end
      end

      # The app's output. On the Log tab it scrolls back (it follows the newest line otherwise).
      private def log_card(frame : Frame, rect : Rect, title : String, full : Bool = false) : Nil
        return if rect.h < 3

        lines, offset, range = Hud.window(log.to_a, rect.h - 2, full ? scroll(Tab::Log) : 0, tail: true)
        @scrolls[Tab::Log] = offset if full
        inner = frame.card(rect, title, range || "#{lines.size} of #{log.size}")
        @page = Math.max(1, inner.h - 1) if full
        lines.each_with_index do |entry, index|
          tone = entry.error ? Token::Amber : Token::Text
          tone = Token::Red if entry.line.includes?("ERROR") || entry.line.includes?("Error")
          frame.text(inner.x, inner.y + index, entry.line.gsub(/\e\[[0-9;]*[A-Za-z]/, ""), tone, max: inner.w)
        end
        frame.text(inner.x, inner.y, "The app's output appears here", Token::Muted) if lines.empty?
      end

      private def draw_error(frame : Frame, body : Rect) : Nil
        error = @error || return
        g = frame.glyphs
        serving = @pid ? "the app keeps running the previous build (pid #{@pid})" : "the app is not running"
        badge = @last_build_seconds.try { |seconds| Widgets.duration(seconds) }
        inner = frame.card(body, "Build failed · #{serving}", badge, border: Token::Red, title_color: Token::Red)
        y = inner.y + 1
        if location = error.location
          frame.line(inner.x, y, [Seg["#{g.fail} ", Token::Red], Seg[location, Token::Blue]], inner.w)
          y += 2
        end
        error.excerpt.each do |line|
          break if y >= inner.bottom - 2
          next if line.starts_with?("In ") && error.location
          tone = if line.starts_with?("Error:")
                   Token::Red
                 elsif line.matches?(/^\s*\d+ \|/)
                   Token::Text
                 elsif line.includes?('^')
                   Token::Red
                 else
                   Token::Muted
                 end
          frame.text(inner.x + 1, y, line, tone, max: inner.w - 1)
          y += 1
        end
        frame.text(inner.x, inner.bottom - 1, "#{g.pointer} Save a fix and azu dev builds again; this card closes on the next good build.", Token::Muted, max: inner.w)
      end

      private def status_line(frame : Frame, width : Int32, y : Int32) : Nil
        home = ENV["HOME"]?
        directory = home && @directory.starts_with?(home) ? "~#{@directory.lchop(home)}" : @directory
        left = [Seg["cli #{@cli_rss.try { |bytes| Widgets.bytes(bytes) } || "—"}", Token::Muted], Seg[" · #{directory}", Token::Muted]]
        @branch.try { |branch| left << Seg[" · #{branch}", Token::Muted] }
        right = "#{@watching} "
        frame.line(1, y, left, width - Width.of(right) - 3)
        frame.text(width - Width.of(right) - 1, y, right, Token::Muted)
      end

      private def number(value : JSON::Any?, digits : Int32) : String
        return "—" unless value
        if int = value.as_i64?
          int.to_s
        elsif float = value.as_f?
          digits == 0 ? float.round.to_i64.to_s : float.round(digits).to_s
        else
          "—"
        end
      end

      private def positive?(value : JSON::Any?) : Bool
        (value.try(&.as_i64?) || value.try(&.as_f?) || 0) > 0
      end

      private def method_color(method : String) : Token
        case method
        when "GET", "HEAD"  then Token::Blue
        when "POST"         then Token::Cyan
        when "PATCH", "PUT" then Token::Purple
        when "DELETE"       then Token::Red
        else                     Token::Muted
        end
      end

      private def status_color(status : Int32) : Token
        return Token::Red if status >= 500
        return Token::Amber if status >= 400
        Token::Green
      end
    end
  end
end
