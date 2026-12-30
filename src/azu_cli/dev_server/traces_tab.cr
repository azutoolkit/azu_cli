require "./diagnostic_tabs"

module AzuCLI::DevServer
  # The requests and jobs of the app with what each one did, from the `traces` of its snapshot: names and times, a bar
  # placed where each operation ran. The statements are in the browser's dashboard.
  module TracesTab
    LANE  = 24
    KINDS = {"sql" => "SQL", "transaction" => "txn", "cache" => "cache", "redis" => "Redis", "component" => "comp.",
             "mail" => "mail", "model" => "model", "http" => "HTTP"}

    def self.items(snapshot : JSON::Any?) : Array(UI::Inspector::Item)
      DiagnosticData.rows(snapshot, "traces", 100).select(&.as_h?).map { |row| item(row) }
    end

    private def self.item(row : JSON::Any) : UI::Inspector::Item
      job = DiagnosticData.text(row, "kind") == "job"
      name = job ? DiagnosticData.text(row, "endpoint") : DiagnosticData.text(row, "path")
      failed = flag?(row, "failed")
      status = job ? (failed ? "failed" : "done") : DiagnosticData.text(row, "status")
      took = DiagnosticData.number(row, "ms")
      spans = DiagnosticData.rows(row, "spans", 100).select(&.as_h?)
      repeated = spans.any? { |span| flag?(span, "repeated") }
      label = "#{DiagnosticData.text(row, "method")} #{name[0, 256]}  #{status}  #{took}ms#{"  N+1" if repeated}"

      details = [label, "Time: #{DiagnosticData.text(row, "at")}", "#{job ? "Queue" : "Endpoint"}: #{DiagnosticData.text(row, job ? "path" : "endpoint")[0, 256]}",
                 "Request: #{DiagnosticData.text(row, "request_id")[0, 128]}", ""]
      total = Math.max(DiagnosticData.number(row, "end_ms"), took)
      details.concat(spans.empty? ? ["No query, cache read, mail or call was recorded"] : spans.map { |span| line(span, total) })
      hidden = DiagnosticData.number(row, "operations").to_i - spans.size
      details << "" << "#{hidden} more in the browser's dashboard" if hidden > 0
      details << "" << "A SELECT marked N+1 ran again with only its values changing: load the rows in one query." if repeated
      UI::Inspector::Item.new("trace:#{DiagnosticData.text(row, "id")[0, 32]}", label, details)
    end

    private def self.line(span : JSON::Any, total : Float64) : String
      start, took = DiagnosticData.number(span, "start"), DiagnosticData.number(span, "ms")
      source = DiagnosticData.text(span, "source")[0, 16]
      depth = DiagnosticData.number(span, "depth").to_i.clamp(0, 6)
      mark = flag?(span, "failed") ? " ✗" : (flag?(span, "repeated") ? " N+1" : "")
      "#{lane(start, took, total)} #{took.round(2).to_s.rjust(8)}ms #{(KINDS[source]? || source).ljust(5)} #{"  " * depth}#{DiagnosticData.text(span, "name")[0, 200]}#{mark}"
    end

    # `··██····`: where in the whole an operation ran.
    protected def self.lane(start : Float64, took : Float64, total : Float64) : String
      return "·" * LANE unless total > 0
      from = (start / total * LANE).clamp(0.0, LANE - 1.0).to_i
      width = (took / total * LANE).round.clamp(1.0, (LANE - from).to_f).to_i
      "·" * from + "█" * width + "·" * (LANE - from - width)
    end

    private def self.flag?(row : JSON::Any, key : String) : Bool
      DiagnosticData.field(row, key).try(&.as_bool?) || false
    end
  end
end
