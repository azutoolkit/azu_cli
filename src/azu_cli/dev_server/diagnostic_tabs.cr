require "../ui"
require "json"

module AzuCLI::DevServer
  # Tolerates absent fields from older apps; no unchecked JSON casts in the render path.
  module DiagnosticData
    def self.field(value : JSON::Any?, key : String) : JSON::Any?
      value.try(&.as_h?).try(&.[key]?)
    end

    def self.rows(value : JSON::Any?, key : String, limit = 100) : Array(JSON::Any)
      field(value, key).try(&.as_a?).try(&.first(limit)) || [] of JSON::Any
    end

    def self.text(value : JSON::Any?, key : String, fallback = "—") : String
      found = field(value, key)
      return fallback unless found
      found.as_s? || (found.raw.nil? ? fallback : found.to_json)
    end

    def self.number(value : JSON::Any?, key : String) : Float64
      found = field(value, key)
      number = found.try { |item| item.as_f? || item.as_i64?.try(&.to_f) } || 0.0
      number.finite? ? number : 0.0
    end
  end

  # `azu/mail` deliveries and registered previews, from the app's `mailers` section. Metadata only: the app never
  # exports an address, a subject or a body.
  module MailersTab
    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      items = DiagnosticData.rows(data, "recent", 100).each_with_index.compact_map do |(row, index)|
        next unless row.as_h?
        name = DiagnosticData.text(row, "name")[0, 128]
        at = DiagnosticData.text(row, "at", "")
        outcome = DiagnosticData.text(row, "outcome")
        label = "#{clock(at)} #{outcome.ljust(9)} #{name}"
        if DiagnosticData.field(row, "transport").try(&.as_s?)
          label += " · #{DiagnosticData.text(row, "transport")} · #{DiagnosticData.text(row, "recipients")} to · #{DiagnosticData.text(row, "ms")} ms"
        end
        details = ["#{name}: #{outcome}", "Time: #{at}", "Transport: #{DiagnosticData.text(row, "transport", "not reported")}",
                   "Recipients: #{DiagnosticData.text(row, "recipients", "not reported")}",
                   "Duration: #{DiagnosticData.text(row, "ms", "not reported")} ms"]
        DiagnosticData.field(row, "error").try(&.as_s?).try { |error| details << "Error: #{error[0, 512]}" }
        details << "" << "Addresses, subject and body are never exported."
        UI::Inspector::Item.new("delivery:#{at}:#{name}:#{index}", label, details)
      end.to_a
      DiagnosticData.rows(data, "registered", 100).each do |row|
        next unless row.as_h?
        name = DiagnosticData.text(row, "name")[0, 128]
        items << UI::Inspector::Item.new("preview:#{name}", "preview   #{name}",
          ["#{name}: static preview", ""] + DiagnosticData.text(row, "preview", "Preview not supplied").lines.first(100).map(&.[0, 1024]))
      end
      items
    end

    # The time of day of an RFC 3339 stamp; the stamp itself when it is something else.
    def self.clock(at : String) : String
      Time.parse_rfc3339(at).to_local.to_s("%H:%M:%S")
    rescue Time::Format::Error | ArgumentError
      at[0, 25]
    end
  end

  # What the app did with the files of `azu/storage`, newest first, then the services it knows, from the app's
  # `storage` section. Metadata only: the app never exports a key, a file's name or an address.
  module StorageTab
    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      operations = DiagnosticData.rows(data, "recent", 100).select(&.as_h?).map_with_index { |row, index| operation(row, index) }
      operations + DiagnosticData.rows(data, "services", 50).select(&.as_h?).map { |row| service(row) } +
        DiagnosticData.rows(data, "tools", 20).select(&.as_h?).map { |row| program(row) }
    end

    def self.operation(row : JSON::Any, index : Int32) : UI::Inspector::Item
      name = DiagnosticData.text(row, "operation")[0, 32]
      service = DiagnosticData.text(row, "service")[0, 128]
      at = DiagnosticData.text(row, "at", "")
      size = bytes(row, "bytes")
      error = DiagnosticData.field(row, "error").try(&.as_s?).try(&.[0, 512])
      label = "#{MailersTab.clock(at)} #{error ? "failed" : "ok    "} #{name.ljust(9)} #{service} · #{size} · #{DiagnosticData.text(row, "ms")} ms"
      details = ["#{name}: #{error ? "failed" : "ok"}", "Time: #{at}", "Service: #{service}", "Size: #{size}",
                 "Duration: #{DiagnosticData.text(row, "ms", "not reported")} ms"]
      details << "Error: #{error}" if error
      details << "" << "Keys, names and addresses of files are never exported."
      UI::Inspector::Item.new("storage:#{at}:#{name}:#{index}", label, details)
    end

    # A program variants, previews or analyses need, from an azu that says so.
    def self.program(row : JSON::Any) : UI::Inspector::Item
      purpose = DiagnosticData.text(row, "purpose")[0, 64]
      package = DiagnosticData.text(row, "package")[0, 64]
      found = DiagnosticData.field(row, "program").try(&.as_s?).try(&.[0, 64])
      details = ["Needed for: #{purpose}", found ? "Found: #{found}" : "Not installed where the app runs", "Package: #{package}"]
      details << "" << "Install #{package}, then restart the app." unless found
      UI::Inspector::Item.new("program:#{purpose}", "program   #{purpose} · #{found || "missing, install #{package}"}", details)
    end

    def self.service(row : JSON::Any) : UI::Inspector::Item
      name = DiagnosticData.text(row, "name")[0, 128]
      kind = DiagnosticData.text(row, "kind")[0, 128].lchop("Service::")
      main = DiagnosticData.field(row, "main").try(&.as_bool?)
      durable = DiagnosticData.field(row, "durable").try(&.as_bool?)
      details = ["#{name}: #{kind}", main ? "New files go here." : "Holds older files."]
      details << "Files are lost when the app stops." if durable == false
      details << "" << "How many files there are: azu storage:status" << "Delete those no record has: azu storage:purge --dry-run"
      UI::Inspector::Item.new("service:#{name}", "service   #{name} · #{kind}#{" · new files" if main}", details)
    end

    # A size as people read it, "—" when the app did not say.
    def self.bytes(value : JSON::Any?, key : String) : String
      DiagnosticData.field(value, key).try(&.as_i64?).try(&.humanize_bytes) || "—"
    end
  end

  # The mail the app received (azu/mailbox), from its `mailbox` section: what is wrong with the setup first, then what
  # happened, newest first, then the mailboxes its routes name. Metadata only: the app never exports an address, a subject
  # or the pattern of a route.
  module MailboxTab
    STATUSES = %w[pending processing delivered failed bounced]

    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      return [] of UI::Inspector::Item unless data.try(&.as_h?)
      mails = DiagnosticData.rows(data, "recent", 100).select(&.as_h?).map_with_index { |row, index| mail(row, index) }
      mailboxes = DiagnosticData.rows(data, "mailboxes", 50).compact_map(&.as_s?).map do |name|
        UI::Inspector::Item.new("mailbox:#{name}", "mailbox   #{name[0, 128]}", ["#{name[0, 256]}: a route names it", "", "Every route in order: azu mailbox:routes"])
      end
      hints(data) + mails + mailboxes
    end

    def self.metrics(data : JSON::Any?) : Array({String, String})
      counts = DiagnosticData.field(data, "counts")
      STATUSES.map { |status| {status.capitalize, DiagnosticData.text(counts, status, "n/a")} } + [{"Routes", DiagnosticData.text(data, "routes", "n/a")}]
    end

    private def self.mail(row : JSON::Any, index : Int32) : UI::Inspector::Item
      at = DiagnosticData.text(row, "at", "")
      status = DiagnosticData.text(row, "status")[0, 32]
      provider = DiagnosticData.text(row, "provider")[0, 128]
      mailbox = DiagnosticData.field(row, "mailbox").try(&.as_s?).try(&.[0, 256])
      place = mailbox || (status == "failed" ? "no route" : "—")
      details = ["#{provider}: #{status}", "Time: #{at}", "Mailbox: #{place}", "Duration: #{DiagnosticData.text(row, "ms", "not reported")} ms"]
      DiagnosticData.field(row, "error").try(&.as_s?).try { |error| details << "Error: #{error[0, 512]}" }
      details << "" << "Every mail there is: azu mailbox:list" << "Addresses and what a mail says are never exported."
      UI::Inspector::Item.new("mail:#{at}:#{provider}:#{index}", "#{MailersTab.clock(at)} #{status.ljust(10)} #{provider} · #{place} · #{DiagnosticData.text(row, "ms")} ms", details)
    end

    private def self.hints(data : JSON::Any?) : Array(UI::Inspector::Item)
      hints = [] of UI::Inspector::Item
      if DiagnosticData.field(data, "routes").try(&.as_i64?) == 0
        hints << hint("the app has no routes", ["No mailbox takes a mail: azu generate mailbox Support support@example.com"])
      end
      pending = DiagnosticData.field(DiagnosticData.field(data, "counts"), "pending").try(&.as_i64?) || 0_i64
      late = DiagnosticData.field(data, "late").try(&.as_i64?) || 0_i64
      if DiagnosticData.field(data, "queued").try(&.as_bool?) == false
        hints << hint("#{waiting(pending)} and no job processes them", ["azu generate joobq, shards install, then azu mailbox:install --force"]) if pending > 0
      elsif late > 0
        hints << hint("#{waiting(late)}: is azu jobs:worker running?", ["For more than 5 minutes. Start it with azu jobs:worker. It looks for waiting mails every 5 minutes."])
      end
      hints
    end

    private def self.waiting(count : Int64) : String
      count == 1 ? "1 mail waits" : "#{count} mails wait"
    end

    private def self.hint(text : String, details : Array(String)) : UI::Inspector::Item
      UI::Inspector::Item.new("hint:#{text}", "hint      #{text}", [text, ""] + details)
    end
  end

  # The flags of `azu/features`, from the app's `flags` section: read-only, and without scope ids.
  module FeaturesTab
    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      DiagnosticData.rows(data, "list", 200).compact_map do |row|
        next unless row.as_h?
        name = DiagnosticData.text(row, "name")[0, 64]
        active = DiagnosticData.field(row, "active").try(&.as_bool?)
        state = active.nil? ? "?  " : (active ? "on " : "off")
        source = DiagnosticData.text(row, "source")
        percentage = DiagnosticData.field(row, "percentage").try(&.as_i64?)
        scoped = DiagnosticData.field(row, "scoped").try(&.as_i64?) || 0_i64
        label = "#{state} #{name} · #{source}"
        label += " · #{percentage}%" if percentage
        label += " · #{scoped} scoped" if scoped > 0
        details = ["#{name}: #{state.strip} for a request without a scope", "Decided by: #{source}",
                   "Default: #{DiagnosticData.text(row, "default")}", "Rollout: #{percentage ? "#{percentage}%" : "none"}",
                   "Scopes with a switch of their own: #{scoped}"]
        DiagnosticData.field(row, "description").try(&.as_s?).try { |text| details << "" << text[0, 512] }
        details << "" << "Read-only. Change a flag with Azu::Features.enable, disable or rollout, or FEATURE_#{name.upcase}."
        UI::Inspector::Item.new("flag:#{name}", label, details)
      end
    end
  end

  # The durable runs of `azu/runs`, from the app's `runs` section: names, states and who started them, never a
  # run's input or output. The runs waiting for a person come first. Read-only: a person decides an approval with
  # `azu runs:approve` at a terminal.
  module RunsTab
    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      rows = DiagnosticData.rows(data, "list", 100).select(&.as_h?)
      waiting, others = rows.partition { |row| DiagnosticData.field(row, "waiting").try(&.as_s?) }
      (waiting + others).map { |row| item(row) }
    end

    def self.item(row : JSON::Any) : UI::Inspector::Item
      id = DiagnosticData.text(row, "id")[0, 64]
      name = DiagnosticData.text(row, "name")[0, 64]
      status = DiagnosticData.text(row, "status")[0, 24]
      agent = DiagnosticData.field(row, "agent").try(&.as_bool?) || false
      actor = DiagnosticData.text(row, "actor", "-")[0, 64]
      who = agent ? "#{actor} (agent)" : actor
      step = DiagnosticData.field(row, "waiting").try(&.as_s?).try(&.[0, 64])
      label = "#{status.ljust(10)} #{name} · #{who}"
      label += " · waits on #{step}" if step
      details = ["#{name}: #{status}", "Run: #{id}", "Started by: #{who}", "Started: #{started(row)}"]
      DiagnosticData.field(row, "error").try(&.as_s?).try { |error| details << "Error: #{error[0, 512]}" }
      if step
        details << "" << "Waiting for a person to decide #{step}:" << "  azu runs:approve #{id} #{step}"
      end
      details << "" << "Details: azu runs:show #{id}"
      UI::Inspector::Item.new("run:#{id}", label, details)
    end

    def self.started(row : JSON::Any) : String
      DiagnosticData.field(row, "started_at").try(&.as_i64?).try { |millis| Time.unix_ms(millis).to_local.to_s("%Y-%m-%d %H:%M:%S") } || "not reported"
    end
  end

  class ErrorsTab
    getter inspector = UI::Inspector.new
    getter? available = false

    def update(snapshot : JSON::Any) : Nil
      errors = DiagnosticData.field(snapshot, "errors")
      @available = !errors.nil? && !!errors.try(&.as_a?)
      rows = errors.try(&.as_a?).try(&.first(100)) || [] of JSON::Any
      inspector.replace(rows.compact_map do |row|
        next unless row.as_h?
        details = ["#{DiagnosticData.text(row, "class")}: #{DiagnosticData.text(row, "message")}",
                   "Request: #{DiagnosticData.text(row, "route")}", "", "RFC 7807 problem details:",
                   DiagnosticData.field(row, "problem").try(&.to_pretty_json) || "Not supplied",
                   "", "Request parameters (redacted by app):", DiagnosticData.field(row, "params").try(&.to_pretty_json) || "Not supplied",
                   "", "Stack trace:"]
        DiagnosticData.rows(row, "frames", 100).each { |entry| details << (entry.as_s? || entry.to_json) }
        UI::Inspector::Item.new(DiagnosticData.text(row, "id"),
          "#{DiagnosticData.text(row, "at")} #{DiagnosticData.text(row, "route")} #{DiagnosticData.text(row, "class")}", details)
      end)
    end

    def key(key : UI::Key) : Bool
      inspector.key(key)
    end

    def draw(frame : UI::Frame, rect : UI::Rect) : Nil
      inspector.draw(frame, rect, "Errors", available? ? "No captured exceptions" : "Waiting for errors · update azu/dev telemetry")
    end
  end

  class SQLTab
    getter inspector = UI::Inspector.new
    @data : JSON::Any?

    # SchemaAdapter forwards crystal-db's 0 = unlimited capacity. Native engine
    # pools use a positive bound; zero is not an exhausted zero-slot pool.
    def self.pool_capacity(pool : JSON::Any?) : String
      maximum = DiagnosticData.field(pool, "max").try(&.as_i64?)
      return "—" unless maximum && maximum >= 0
      maximum == 0 ? "unlimited" : maximum.to_s
    end

    def update(snapshot : JSON::Any) : Nil
      @data = DiagnosticData.field(snapshot, "sql")
      inspector.replace(self.class.items(@data))
    end

    # Both HUDs consume the same producer contract: older Azu versions export
    # slowest samples, newer versions also export recent queries and origins.
    def self.items(data : JSON::Any?) : Array(UI::Inspector::Item)
      rows = DiagnosticData.rows(data, "recent", 200)
      rows = DiagnosticData.rows(data, "slowest", 200) if rows.empty?
      items = rows.compact_map do |row|
        next unless row.as_h?
        sql = DiagnosticData.text(row, "sql")[0, 4096]
        origin = DiagnosticData.text(row, "caller", DiagnosticData.text(row, "model", DiagnosticData.text(row, "endpoint")))
        UI::Inspector::Item.new(DiagnosticData.text(row, "id", sql),
          "#{DiagnosticData.text(row, "at", "")} #{DiagnosticData.text(row, "ms")} ms #{origin} #{sql}",
          [sql, "", "Duration: #{DiagnosticData.text(row, "ms")} ms", "Origin: #{origin}",
           "Pool wait: #{DiagnosticData.text(row, "pool_wait_ms")} ms", "Endpoint: #{DiagnosticData.text(row, "endpoint")}"])
      end
      alerts = DiagnosticData.rows(data, "n_plus_one", 30)
      alerts.each_with_index do |alert, index|
        sql = DiagnosticData.text(alert, "sql")[0, 4096]
        items << UI::Inspector::Item.new("n+1:#{index}:#{sql}", "N+1 ×#{DiagnosticData.text(alert, "count")} #{sql}",
          ["N+1 ×#{DiagnosticData.text(alert, "count")}", sql, DiagnosticData.text(alert, "caller"), DiagnosticData.text(alert, "endpoint"), DiagnosticData.text(alert, "suggestion")])
      end
      items
    end

    def self.feed_label(data : JSON::Any?) : String
      DiagnosticData.rows(data, "recent", 1).empty? && !DiagnosticData.rows(data, "slowest", 1).empty? ? "slowest sample" : "recent queries"
    end

    def key(key : UI::Key) : Bool
      inspector.key(key)
    end

    def self.draw_metrics(frame : UI::Frame, rect : UI::Rect, data : JSON::Any?) : UI::Rect
      metrics, body = rect.split_top(Math.min(5, Math.max(0, rect.h - 6)))
      unless metrics.empty?
        left, right = metrics.columns(2, 1)
        pool = DiagnosticData.field(data, "pool")
        inner = frame.card(left, "SQL · Pool")
        unless inner.empty?
          frame.text(inner.x, inner.y, "#{DiagnosticData.text(data, "total")} queries · avg #{DiagnosticData.text(data, "avg_ms")} ms", UI::Token::Cyan, max: inner.w)
          if inner.h > 1
            frame.text(inner.x, inner.y + 1, "checkouts #{DiagnosticData.text(pool, "in_flight")}/#{pool_capacity(pool)} · idle #{DiagnosticData.text(pool, "idle")}", UI::Token::Muted, max: inner.w)
          end
          alerts = DiagnosticData.rows(data, "n_plus_one", 100)
          frame.text(inner.x, inner.y + 2, "N+1 warnings: #{alerts.size} · slow #{DiagnosticData.text(data, "slow")}", UI::Token::Amber, max: inner.w) if inner.h > 2
        end
        inner = frame.card(right, "Latency histogram · ms")
        buckets = DiagnosticData.rows(data, "histogram", 10)
        lines = buckets.map { |bucket| "#{DiagnosticData.text(bucket, "label")} #{"█" * DiagnosticData.number(bucket, "bar").to_i.clamp(0, 12)} #{DiagnosticData.text(bucket, "count")}" }
        lines << "Not supplied by this exporter" if lines.empty?
        # Three compact rows preserve every bucket in a short metrics card.
        lines.each_slice(2).with_index do |pair, index|
          break if index >= inner.h
          frame.text(inner.x, inner.y + index, pair.join("  "), UI::Token::Cyan, max: inner.w)
        end
      end
      body
    end

    def draw(frame : UI::Frame, rect : UI::Rect) : Nil
      return if rect.empty?
      body = self.class.draw_metrics(frame, rect, @data)
      inspector.draw(frame, body, "Live queries · N+1", @data ? "No captured queries" : "Waiting for azu/cql telemetry")
    end
  end
end
