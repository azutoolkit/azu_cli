require "./diagnostic_tabs"

module AzuCLI::DevServer
  # The deploys of this checkout, from the `deploy` stream of Flint's `flint/dev` in the app: ids, steps, hosts,
  # progress and the last lines of the newest one. Read-only: promoting, aborting and rolling back are commands
  # that a person runs.
  class DeploymentsTab
    MISSING = "No deploy data · require \"flint/dev\" in a project that has a deploy.yml"
    MARKS   = {"done" => "✓", "started" => "…", "failed" => "✗", "unreachable" => "✗", "undoing" => "…", "undone" => "↩",
               "undo_failed" => "✗"}

    getter received : Time::Instant?
    @data : JSON::Any?

    def reset : Nil
      @data = nil
      @received = nil
    end

    def update(snapshot : JSON::Any, now : Time::Instant) : Nil
      @data = DiagnosticData.field(snapshot, "deploy")
      @received = now
    end

    def available? : Bool
      !@data.nil?
    end

    def empty_message : String
      available? ? "Nothing is deployed from this checkout yet · flint deploy" : MISSING
    end

    def metrics : Array({String, String})
      newest = DiagnosticData.rows(@data, "recent", 1).first?
      [{"Service", DiagnosticData.text(@data, "service", "n/a")}, {"Serving", DiagnosticData.text(@data, "serving", "n/a")},
       {"Newest", newest ? status(newest) : "n/a"}]
    end

    def items : Array(UI::Inspector::Item)
      DiagnosticData.rows(@data, "recent", 50).select(&.as_h?).map { |row| item(row) }
    end

    private def item(row : JSON::Any) : UI::Inspector::Item
      id = DiagnosticData.text(row, "id")[0, 64]
      kind = DiagnosticData.text(row, "kind")[0, 24]
      version = DiagnosticData.text(row, "version")[0, 24]
      details = ["#{kind} #{id}: #{status(row)}", "Started: #{time(row)}", "Commit: #{version}"]
      DiagnosticData.field(row, "reason").try(&.as_s?).try { |reason| details << "Turned back: #{reason[0, 512]}" }
      details.concat(advice(row, id)) << "" << "Steps:"
      DiagnosticData.rows(row, "steps", 60).each { |step| details.concat(step_lines(step)) }
      lines = DiagnosticData.rows(row, "lines", 100).compact_map(&.as_s?)
      details << "" << "Output:" unless lines.empty?
      details.concat(lines.map(&.[0, 1024]))
      UI::Inspector::Item.new("deploy:#{id}", "#{status(row).ljust(12)} #{kind} #{id} · #{version}", details)
    end

    private def status(row : JSON::Any) : String
      DiagnosticData.text(row, "status")[0, 24].tr("_", " ")
    end

    private def advice(row : JSON::Any, id : String) : Array(String)
      case DiagnosticData.text(row, "status")
      when "waiting"                       then ["", "Waiting for a person:", "  flint promote #{id}", "  flint abort #{id}"]
      when "open", "undoing", "tidying_up" then ["", "If nothing works on it any more:", "  flint deploy --resume #{id}"]
      else                                      [] of String
      end
    end

    private def step_lines(step : JSON::Any) : Array(String)
      name = DiagnosticData.text(step, "id")[0, 64]
      DiagnosticData.rows(step, "targets", 100).flat_map do |target|
        progress = DiagnosticData.text(target, "progress")[0, 24]
        lines = ["#{MARKS[progress]? || "·"} #{name.ljust(18)} #{DiagnosticData.text(target, "host")[0, 128]}  #{progress.tr("_", " ")}"]
        DiagnosticData.field(target, "error").try(&.as_s?).try { |error| lines << "    #{error[0, 512]}" }
        lines
      end
    end

    private def time(row : JSON::Any) : String
      DiagnosticData.field(row, "at").try(&.as_i64?).try { |millis| Time.unix_ms(millis).to_local.to_s("%Y-%m-%d %H:%M:%S") } || "not reported"
    end
  end
end
