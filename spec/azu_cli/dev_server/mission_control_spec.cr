require "../../spec_helper"

private alias MC = AzuCLI::DevServer::MissionControl
private alias MCUI = AzuCLI::UI
private alias MCE = AzuCLI::DevServer::Events

private def mission
  MC.new(AzuCLI::DevServer::Hud.new("store", "4000", "development", "watching src"), "store", true)
end

private def mission_frame(screen, width = 136, height = 40)
  frame = MCUI::Frame.new(width, height, MCUI::StyleTable.new(MCUI::Theme.new(MCUI::ColorDepth::TrueColor)))
  screen.view(frame)
  frame
end

describe MC do
  it "uses unique shortcuts in sidebar order and cycles sections without stealing search text" do
    screen = mission
    MC::SHORTCUTS.values.uniq.size.should eq MC::SHORTCUTS.size
    expected = {MC::Tab::Dashboard, MC::Tab::Errors, MC::Tab::Tracing, MC::Tab::Logs,
                MC::Tab::Profiler, MC::Tab::Auth, MC::Tab::Database, MC::Tab::Cache,
                MC::Tab::JoobQ, MC::Tab::Jobs, MC::Tab::Components, MC::Tab::Mailers}
    "1234567890cm".each_char.with_index do |char, index|
      screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char))
      screen.tab.should eq expected[index]
    end
    screen.update(MCUI::Key.new(MCUI::KeyCode::AltRight))
    screen.tab.should eq MC::Tab::Features
    screen.update(MCUI::Key.new(MCUI::KeyCode::AltRight))
    screen.tab.should eq MC::Tab::Storage
    screen.update(MCUI::Key.new(MCUI::KeyCode::AltRight))
    screen.tab.should eq MC::Tab::Mailbox
    screen.update(MCUI::Key.new(MCUI::KeyCode::AltRight))
    screen.tab.should eq MC::Tab::Dashboard
    screen.update(MCUI::Key.new(MCUI::KeyCode::AltLeft))
    screen.tab.should eq MC::Tab::Mailbox
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'm'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '/'))
    "123?cm".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    screen.query.should eq "123?cm"
    screen.tab.should eq MC::Tab::Mailers
    screen.update(MCUI::Key.new(MCUI::KeyCode::Esc))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'n'))
    screen.tab.should eq MC::Tab::SQL
    screen.query.should eq "N+1"
  end

  it "keeps embedded job navigation separate from global numbers and makes help dismissible" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '9'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, ']'))
    mission_frame(screen).to_text.should contain "[ / ] Workflows"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '?'))
    mission_frame(screen).to_text.should contain "Keyboard hints"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Esc))
    mission_frame(screen).to_text.should_not contain "Keyboard hints"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, ']'))
    mission_frame(screen).to_text.should contain "[ / ] DLQ"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '1'))
    screen.tab.should eq MC::Tab::Dashboard
  end

  it "lists Develop tools in order and reaches every screen on compact and wide terminals" do
    screen = mission
    expected = {MC::Tab::Commands, MC::Tab::Console, MC::Tab::Build, MC::Tab::Config,
                MC::Tab::Generators, MC::Tab::Serve, MC::Tab::Server, MC::Tab::Pipeline, MC::Tab::Doctor,
                MC::Tab::Components, MC::Tab::Mailers, MC::Tab::Features, MC::Tab::Storage, MC::Tab::Mailbox}
    # Deployments is listed once the app sends deploys: see deployments_tab_spec.cr.
    MC::NAVIGATION.to_a.last(15).should eq expected.to_a + [MC::Tab::Deployments]
    [{200, 60}, {140, 45}, {100, 30}, {80, 24}].each do |width, height|
      screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'x'))
      expected.each_with_index do |section, index|
        screen.tab.should eq section
        frame = mission_frame(screen, width, height)
        frame.to_text.should contain "Develop"
        frame.to_text.lines.size.should eq height
        screen.update(MCUI::Key.new(MCUI::KeyCode::AltRight))
      end
      screen.tab.should eq MC::Tab::Dashboard
    end
  end

  it "runs dedicated diagnostics and routes through the control runner and reuses the server lifecycle" do
    called = [] of String
    commands = [AzuCLI::DevServer::Control::Command.new("doctor", "Health", ["doctor"]),
                AzuCLI::DevServer::Control::Command.new("routes", "App", ["routes"])]
    workspace = AzuCLI::DevServer::Hud.new("store", "4000", "development", "", commands: commands,
      on_rebuild: -> { called << "restart"; nil }, on_control: ->(command : AzuCLI::DevServer::Control::Command) { called << command.id; nil })
    screen = MC.new(workspace, "store")
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'D'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    called.should eq ["doctor"]
    screen.update(MCE::ControlFinished.new("doctor", 0, "9 ok, 0 warnings, 0 failures", 0.1))
    mission_frame(screen).to_text.should contain "9 ok, 0 warnings, 0 failures"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'a'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.update(MCE::ControlFinished.new("routes", 0, "GET /products Products::Index", 0.1))
    mission_frame(screen).to_text.should contain "GET /products Products::Index"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'S'))
    mission_frame(screen).to_text.should contain "Server output"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    called.should eq ["doctor", "routes", "restart"]
    60.times { |i| screen.update(MCE::LogLine.new("serve line #{i}")) }
    mission_frame(screen, 80, 24).to_text.should contain "serve line 59"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Home))
    mission_frame(screen, 80, 24).to_text.should contain "serve line 0"
  end

  it "opens the generator editor from Develop and executes only after review" do
    submitted = [] of Array(String)
    screen = MC.new(AzuCLI::DevServer::Hud.new("store", "4000", "development", ""), "store",
      on_command: ->(command : AzuCLI::DevServer::Control::Command) { submitted << command.args; true })
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'g'))
    screen.tab.should eq MC::Tab::Generators
    mission_frame(screen).to_text.should contain "Generators"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    "model Product name:string".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    submitted.should be_empty
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'y'))
    submitted.should eq [["generate", "model", "Product", "name:string"]]
  end

  it "renders the web dashboard hierarchy and opens a focused card" do
    screen = mission
    screen.update(MCE::Telemetry.new(JSON.parse(File.read("spec/fixtures/telemetry/azu-dashboard-v1.json"))))
    text = mission_frame(screen, 200, 60).to_text
    ["Overview", "System health", "All systems nominal", "Uptime", "Memory (RSS)", "Latency", "Active routes", "Traffic", "Errors", "Cache", "Database", "Components", "Runtime"].each { |label| text.should contain label }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Tab))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Tab))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::Tracing
  end

  it "aligns five cards on each row above highlighted log and query feeds" do
    screen = mission
    screen.update(MCE::Telemetry.new(JSON.parse(File.read("spec/fixtures/telemetry/azu-dashboard-v1.json"))))
    screen.update(MCE::LogLine.new("INFO newest overview event"))
    [{200, 60}, {140, 45}].each do |width, height|
      rows = mission_frame(screen, width, height).to_text.lines.map { |line| line.chars.skip(22).join }
      first = rows.find { |line| line.includes?("Memory (RSS)") }.not_nil!
      second = rows.find { |line| line.includes?("Cache") && line.includes?("Runtime") }.not_nil!
      {"Uptime", "Memory (RSS)", "Latency", "Active routes", "Traffic"}.zip({"Errors", "Cache", "Database", "Components", "Runtime"}).each do |top, bottom|
        first.index(top).should eq second.index(bottom)
      end
      feeds = rows.index { |line| line.includes?("Latest logs") && line.includes?("Latest queries") }.not_nil!
      feeds.should be > rows.index(second).not_nil!
      rows.join.should contain "newest overview event"
      rows.join.should contain "SELECT"
    end
    10.times { screen.update(MCUI::Key.new(MCUI::KeyCode::Tab)) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Tab))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::SQL
  end

  it "pages to both feeds on a compact terminal and scrolls or filters recent logs" do
    screen = mission
    screen.update(MCE::Telemetry.new(JSON.parse(File.read("spec/fixtures/telemetry/azu-dashboard-v1.json"))))
    30.times { |i| screen.update(MCE::LogLine.new("INFO overview event #{i}")) }
    10.times do
      break if mission_frame(screen, 80, 24).to_text.includes?("Latest logs")
      screen.update(MCUI::Key.new(MCUI::KeyCode::Char, ']'))
    end
    text = mission_frame(screen, 80, 24).to_text
    text.should contain "Latest logs"
    text.should contain "Latest queries"
    text.should contain "overview event 29"
    screen.update(MCUI::Key.new(MCUI::KeyCode::End))
    mission_frame(screen, 80, 24).to_text.should contain "overview event 0"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'f'))
    mission_frame(screen, 80, 24).to_text.should contain "overview event 29"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '/'))
    "missing".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    mission_frame(screen, 80, 24).to_text.should contain "No matching entries"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Esc))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::Logs
  end

  it "offers a bottom-right launcher for SQL, N+1 and schema without a second screen" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::CtrlP))
    "sql".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    frame = mission_frame(screen, 156, 46)
    rows = frame.to_text.lines
    row = rows.index { |line| line.includes?("Navigate") && line.includes?("╭") }.not_nil!
    row.should be > 23
    rows[row].index("Navigate").not_nil!.should be > 78
    frame.to_text.should contain "Inspect N+1 SQL queries"
    frame.to_text.should contain "Open SQL schema explorer"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Down))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::SQL
    screen.query.should eq "N+1"
  end

  it "keeps the overview, launcher and every section bounded at small and large sizes" do
    screen = mission
    screen.update(MCE::LogLine.new("\e[2JINFO " + "long log " * 100))
    [{48, 14}, {80, 24}, {104, 32}, {156, 46}].each do |(width, height)|
      {'1', 's', '6', 'i'}.each do |tab|
        screen.update(MCUI::Key.new(MCUI::KeyCode::Char, tab))
        2.times do
          text = mission_frame(screen, width, height).to_text
          text.should_not contain '\e'
          text.lines.size.should eq height
          text.lines.each { |line| line.size.should be <= width }
          screen.update(MCUI::Key.new(MCUI::KeyCode::CtrlP))
        end
      end
    end
  end

  it "keeps console input and all development panels inside the new workspace" do
    workspace = AzuCLI::DevServer::Hud.new("store", "4000", "development", "watching src")
    screen = MC.new(workspace, "store", true)
    {'d', '2', 'x', '`', 'v'}.each do |shortcut|
      screen.update(MCUI::Key.new(MCUI::KeyCode::CtrlP))
      # Select through the palette so console text cannot intercept navigation.
      label = {'d' => "Build", '2' => "Errors", 'x' => "Commands", '`' => "Console", 'v' => "Config"}[shortcut]
      label.each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
      screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
      screen.tab.to_s.should eq label
      text = mission_frame(screen).to_text
      text.should contain "OBSERVE"
      text.should contain "store / #{label == "Errors" ? "Observe" : "Develop"} / #{label}"
      text.should_not contain "[1] Overview"
      text.should_not contain "Esc mission control"
    end
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '`'))
    "1 + 2".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    workspace.editor.text.should eq "1 + 2"
    screen.update(MCUI::Key.new(MCUI::KeyCode::CtrlP))
    "SQL".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::SQL
    workspace.editor.text.should eq "1 + 2"
  end

  it "continues to ingest telemetry while console is visible" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '`'))
    screen.update(MCE::Telemetry.new(JSON.parse(%({"v":1,"sql":{"slowest":[{"sql":"SELECT arrived_in_console","ms":1.0}]}}))))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Esc))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 's'))
    mission_frame(screen).to_text.should contain "arrived_in_console"
  end

  it "does not carry command confirmation to a different panel" do
    requested = [] of String
    workspace = AzuCLI::DevServer::Hud.new("store", "4000", "development", "", commands: [AzuCLI::DevServer::Control::Command.new("db:migrate", "Database", ["db:migrate"], confirm: true)],
      on_control: ->(command : AzuCLI::DevServer::Control::Command) { requested << command.id; nil })
    screen = MC.new(workspace, "store")
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'x'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    workspace.confirming.should_not be_nil
    screen.update(MCUI::Key.new(MCUI::KeyCode::CtrlP))
    "Console".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'y'))
    workspace.editor.text.should eq "y"
    workspace.confirming.should be_nil
    requested.should be_empty
  end

  it "renders the older Azu SQL payload over the telemetry socket in the new tab and overview" do
    # Azu v1's original Telemetry.sql emits slowest, pool and n_plus_one,
    # without recent, ids, timestamps or caller information on query rows.
    payload = JSON.parse(%({"v":1,"sql":{"total":1,"avg_ms":2.5,"slow":0,"pool":null,
      "n_plus_one":[],"slowest":[{"sql":"SELECT name FROM products","ms":2.5}]}}))
    screen = mission
    received = Channel(JSON::Any).new(1)
    server = AzuCLI::DevServer::TelemetryServer.new
    begin
      server.start { |data| received.send(data) }
      UNIXSocket.open(server.path) { |socket| socket.puts(payload.to_json); socket.flush }
      data = select
      when snapshot = received.receive
        snapshot
      when timeout(2.seconds)
        fail "SQL snapshot did not reach the HUD"
      end
      screen.update(MCE::Telemetry.new(data))
      mission_frame(screen).to_text.should contain "Dashboard telemetry unavailable"
      screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 's'))
      text = mission_frame(screen).to_text
      text.should contain "SELECT name FROM products"
      text.should contain "slowest sample"
      text.should contain "2.5 ms"
    ensure
      server.stop
    end
  end

  it "prefers recent SQL, preserves origin and N+1 details, and clears obsolete samples" do
    screen = mission
    screen.update(MCE::Telemetry.new(JSON.parse(%({"v":1,"sql":{
      "recent":[{"id":7,"sql":"SELECT current_name FROM products","ms":1.2,"caller":"product.cr:8"}],
      "slowest":[{"sql":"SELECT obsolete_name FROM products","ms":9}],
      "n_plus_one":[{"sql":"SELECT related FROM products","count":5,"suggestion":"Preload products"}]}}))))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 's'))
    text = mission_frame(screen).to_text
    text.should contain "SELECT current_name"
    text.should contain "product.cr:8"
    text.should contain "N+1 ×5"
    text.should_not contain "obsolete_name"
    screen.update(MCUI::Key.new(MCUI::KeyCode::End))
    mission_frame(screen).to_text.should contain "Preload products"
    screen.update(MCE::Telemetry.new(JSON.parse(%({"v":1,"sql":{"recent":[],"slowest":[],"n_plus_one":[]}}))))
    mission_frame(screen).to_text.should contain "No SQL samples"
    mission_frame(screen).to_text.should_not contain "current_name"
  end

  it "searches navigation and opens SQL without treating typed q as quit" do
    screen = mission
    screen.update(MCUI::Input.parse("\u0010").first)
    screen.menu_open?.should be_true
    "sql".each_char { |char| screen.update(MCUI::Key.new(MCUI::KeyCode::Char, char)).should eq MCUI::Action::Redraw }
    mission_frame(screen).to_text.should contain "Open SQL"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Enter))
    screen.tab.should eq MC::Tab::SQL
    screen.menu_open?.should be_false
  end

  it "keeps Unicode and control bytes inside a bounded frame at every breakpoint" do
    screen = mission
    screen.update(MCE::LogLine.new("\e[2J14:32:08 INFO GET /products 200 4.8ms 漢字"))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '4'))
    [{20, 8}, {48, 14}, {80, 24}, {104, 32}, {136, 40}].each do |(width, height)|
      frame = mission_frame(screen, width, height)
      text = frame.to_text
      text.should_not contain '\e'
      text.split('\n').size.should eq height
      text.lines.each { |line| line.size.should be <= width }
    end
  end

  it "caps log retention and restores the mission shell after opening console" do
    screen = mission
    220.times { |i| screen.update(MCE::LogLine.new("INFO request-#{i}")) }
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '4'))
    text = mission_frame(screen).to_text
    text.should contain "request-219"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, '`'))
    screen.update(MCUI::Key.new(MCUI::KeyCode::Esc))
    screen.tab.should eq MC::Tab::Logs
    mission_frame(screen).to_text.should contain "request-219"
  end

  it "degrades missing or malformed optional telemetry without inventing metrics" do
    screen = mission
    screen.update(MCE::Telemetry.new(JSON.parse(%({"requests":null,"sql":false,"auth":null,"database":1}))))
    mission_frame(screen).to_text.should contain "Dashboard telemetry unavailable"
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'u'))
    mission_frame(screen).to_text.should contain "No adapter data"
  end

  it "matches subsequences without evaluating regular expressions" do
    MC.matches?("GET /products", "gprd").should be_true
    MC.matches?("GET /products", "[.*").should be_false
  end
end

describe MCUI::Highlight do
  it "preserves SQL text while distinguishing keywords, escaped strings and parameters" do
    source = "SELECT name FROM users WHERE label = 'it''s fine' AND id = $1 -- note"
    tokens = MCUI::Highlight.sql(source)
    tokens.map(&.text).join.should eq source
    tokens.find(&.text.==("SELECT")).not_nil!.style.fg.should eq MCUI::Token::Pink
    tokens.find(&.text.==("'it''s fine'")).not_nil!.style.fg.should eq MCUI::Token::Green
    tokens.find(&.text.==("$1")).not_nil!.style.fg.should eq MCUI::Token::Amber
  end

  it "preserves log whitespace and colors status, severity and latency separately" do
    source = "14:32:08  WARN GET /products 200 4.8ms"
    tokens = MCUI::Highlight.log(source)
    tokens.map(&.text).join.should eq source
    tokens.find(&.text.==("WARN")).not_nil!.style.fg.should eq MCUI::Token::Amber
    tokens.find(&.text.==("200")).not_nil!.style.fg.should eq MCUI::Token::Green
    tokens.find(&.text.==("4.8ms")).not_nil!.style.fg.should eq MCUI::Token::Cyan
  end

  it "shows the app's mail deliveries and feature flags, and says when the app sends neither" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'F'))
    screen.tab.should eq MC::Tab::Features
    mission_frame(screen).to_text.should contain "Application adapter not supplied"

    snapshot = {v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      features: {mailers: "enabled", flags: "enabled"},
      mailers:  {registered: [{name: "WelcomeMailer", preview: "Hello"}], delivered: 1, failed: 1,
                recent: [{at: "2026-01-01T10:00:05Z", name: "ResetMailer#reset", outcome: "failed", transport: "smtp",
                          recipients: 1, ms: 30.5, error: "Azu::Mail::DeliveryError"},
                         {at: "2026-01-01T10:00:00Z", name: "WelcomeMailer#welcome", outcome: "delivered", transport: "smtp",
                          recipients: 3, ms: 12.0, error: nil},
                         {at: "2026-01-01T09:59:00Z", name: "ByHand", outcome: "delivered"}]},
      flags: {total: 2, on: 1, list: [
        {name: "new_checkout", active: false, source: "rollout", default: false, percentage: 25, scoped: 2, description: "The new flow"},
        {name: "beta", active: true, source: "default", default: true, percentage: nil, scoped: 0, description: nil},
      ]},
    }}
    screen.update(MCE::Telemetry.new(JSON.parse(snapshot.to_json)))

    text = mission_frame(screen, 220, 50).to_text
    text.should contain "Features · enabled"
    text.should contain "off new_checkout · rollout · 25% · 2 scoped"
    text.should contain "on  beta · default"
    text.should contain "Decided by: rollout"
    text.should contain "The new flow"

    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'm'))
    text = mission_frame(screen, 220, 50).to_text
    text.should contain "Mailers · enabled"
    text.should contain "failed    ResetMailer#reset · smtp · 1 to · 30.5 ms"
    text.should contain "delivered WelcomeMailer#welcome · smtp · 3 to"
    text.should contain "delivered ByHand"
    text.should contain "preview   WelcomeMailer"
    text.should contain "Error: Azu::Mail::DeliveryError"
    text.index!("ResetMailer#reset").should be < text.index!("WelcomeMailer#welcome")
  end

  it "draws the app's middleware pipeline as a flowchart, request down and response back up" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'p'))
    screen.tab.should eq MC::Tab::Pipeline
    mission_frame(screen).to_text.should contain "No samples received"

    screen.update(MCE::Telemetry.new(JSON.parse({v: 1, at: "2026-01-01T10:00:00Z", dashboard: {
      process: {pid: 7, started_at: "2026-01-01T09:00:00Z"},
    }}.to_json)))
    mission_frame(screen).to_text.should contain AzuCLI::DevServer::PipelineTab::NEEDS_AZU

    screen.update(MCE::Telemetry.new(JSON.parse({v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      pipeline: {handlers: [{name: "Azu::Handler::RequestId", note: "Gives the request an id"},
                            {name: "AppAudit", note: nil}]},
    }}.to_json)))
    text = mission_frame(screen, 136, 60).to_text
    text.should contain "Middleware pipeline · 2 handlers · M Mermaid source"
    order = ["Request", "1  Azu::Handler::RequestId", "Gives the request an id", "2  AppAudit", "Router", "Endpoint"].map { |label| text.index!(label) }
    order.should eq order.sort
    text.should contain "↓ request"
    text.should contain "↑ response"

    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'M'))
    text = mission_frame(screen, 136, 60).to_text
    text.should contain "flowchart TD"
    text.should contain %(h1["1 · Azu::Handler::RequestId<br/>Gives the request an id"])
    text.should contain "client ==>|request| h1 ==> h2 ==> router ==> endpoint"
    text.should contain "endpoint -.-> router -.-> h2 -.-> h1 -.->|response| client"
    text.should_not contain "↓ request"
  end

  it "draws the pipeline with ASCII glyphs and scrolls a chain taller than the pane" do
    steps = (1..30).map { |i| AzuCLI::DevServer::PipelineTab::Step.new("Handler#{i}", nil) }
    ascii = AzuCLI::DevServer::PipelineTab.lines(steps, 60, MCUI::Glyphs::ASCII)
    ascii.join("\n").should contain "v request"
    ascii.join("\n").should contain "^ response"
    ascii.each { |line| line.chars.all?(&.ascii?).should be_true }
    ascii.each { |line| MCUI::Width.of(line).should be <= 60 }

    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'p'))
    screen.update(MCE::Telemetry.new(JSON.parse({v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      pipeline: {handlers: steps.map { |step| {name: step.name, note: nil} }},
    }}.to_json)))
    mission_frame(screen).to_text.should_not contain "Handler30"
    screen.update(MCUI::Key.new(MCUI::KeyCode::End))
    text = mission_frame(screen).to_text
    text.should contain "30  Handler30"
    text.should match(/\d+-\d+ of \d+/)
  end

  it "reads a malformed pipeline as missing handlers" do
    AzuCLI::DevServer::PipelineTab.handlers(JSON.parse(%({"handlers": [3, {"note": "x"}, {"name": "Ok"}]}))).not_nil!.map(&.name).should eq ["Ok"]
    AzuCLI::DevServer::PipelineTab.empty_message(JSON.parse(%({"handlers": []}))).should eq AzuCLI::DevServer::PipelineTab::NONE
    AzuCLI::DevServer::PipelineTab.empty_message(nil).should eq AzuCLI::DevServer::PipelineTab::NEEDS_AZU
  end

  it "shows the app's durable runs, the ones waiting for a person first, and says when azu/runs is not loaded" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'R'))
    screen.tab.should eq MC::Tab::Runs
    mission_frame(screen, 220, 50).to_text.should contain "azu/runs not loaded"

    snapshot = {v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      features: {runs: "enabled"},
      runs:     {total: 2, waiting: 1, failed: 1, list: [
        {id: "run-1", name: "deploy", status: "failed", actor: "ada", agent: false, waiting: nil,
         error: "the input is wrong", started_at: 1_767_261_600_000_i64},
        {id: "run-2", name: "deploy", status: "running", actor: "agent-7", agent: true, waiting: "ship",
         error: nil, started_at: 1_767_261_660_000_i64},
      ]},
    }}
    screen.update(MCE::Telemetry.new(JSON.parse(snapshot.to_json)))

    text = mission_frame(screen, 220, 50).to_text
    text.should contain "Runs · enabled"
    text.should contain "Waiting for a person"
    text.should contain "running    deploy · agent-7 (agent) · waits on ship"
    text.should contain "failed     deploy · ada"
    text.index!("agent-7").should be < text.index!("· ada")
    text.should contain "azu runs:approve run-2 ship"
  end

  it "shows what the app did with its files and where it keeps them, and says when azu/storage is not loaded" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'o'))
    screen.tab.should eq MC::Tab::Storage
    mission_frame(screen, 220, 50).to_text.should contain "azu/storage not loaded"

    snapshot = {v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      features: {storage: "enabled"},
      storage:  {
        services: [{name: "s3", kind: "Service::S3", main: true, durable: true}, {name: "scratch", kind: "Memory", main: false, durable: false}],
        operations: 2, failed: 1, uploaded_bytes: 2048, downloaded_bytes: 0,
        recent: [
          {at: "2026-01-01T10:00:05Z", operation: "delete", service: "s3", bytes: nil, ms: 12.5, error: "Azu::Storage::ServiceError"},
          {at: "2026-01-01T10:00:01Z", operation: "upload", service: "s3", bytes: 2048, ms: 30.1, error: nil},
        ],
      },
    }}
    screen.update(MCE::Telemetry.new(JSON.parse(snapshot.to_json)))

    text = mission_frame(screen, 220, 50).to_text
    text.should contain "Storage · enabled"
    text.should contain "Uploaded"
    text.should contain "2.0KiB"
    text.should match(/10:00:05 failed delete +s3 · — · 12\.5 ms/)
    text.should match(/10:00:01 ok +upload +s3 · 2\.0KiB · 30\.1 ms/)
    text.should contain "Error: Azu::Storage::ServiceError"
    text.should contain "service   s3 · S3 · new files"
    text.should contain "service   scratch · Memory"
    [{100, 30}, {80, 24}].each { |width, height| mission_frame(screen, width, height).to_text.should contain "Storage" }
    text.should_not contain "Variants made" # an older azu does not say
    text.should_not contain "program  "
  end

  it "lists the programs variants and previews need, and names the package of a missing one" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'o'))
    snapshot = {v: 1, at: "2026-01-01T10:00:06Z", dashboard: {
      process:  {pid: 7, started_at: "2026-01-01T09:00:00Z"},
      features: {storage: "enabled"},
      storage:  {
        services: [{name: "disk", kind: "Service::Disk", main: true, durable: true}],
        operations: 1, failed: 0, uploaded_bytes: 0, downloaded_bytes: 0, variants: 1,
        tools: [{purpose: "images", program: "vips", package: "libvips-tools"}, {purpose: "images of PDFs", program: nil, package: "poppler-utils"}],
        recent: [{at: "2026-01-01T10:00:05Z", operation: "transform", service: "disk", bytes: 100, ms: 40.0, error: nil}],
      },
    }}
    screen.update(MCE::Telemetry.new(JSON.parse(snapshot.to_json)))
    text = mission_frame(screen, 220, 50).to_text
    text.should contain "transform"
    text.should contain "Variants made"
    text.should contain "program   images · vips"
    text.should contain "program   images of PDFs · missing, install poppler-utils"
  end

  it "shows the mail the app received, and says when azu/mailbox is not loaded or nothing processes it" do
    screen = mission
    screen.update(MCUI::Key.new(MCUI::KeyCode::Char, 'I'))
    screen.tab.should eq MC::Tab::Mailbox
    mission_frame(screen, 220, 50).to_text.should contain "azu/mailbox not loaded"

    mailbox = {
      routes: 2, mailboxes: ["Blog::SupportMailbox"], queued: true, late: 0, events: 3, failed: 1,
      counts: {pending: 0, processing: 0, delivered: 4, failed: 1, bounced: 2},
      recent: [
        {at: "2026-01-01T10:00:05Z", provider: "relay", status: "failed", mailbox: nil, ms: 0.4, error: nil},
        {at: "2026-01-01T10:00:04Z", provider: "relay", status: "failed", mailbox: "Blog::SupportMailbox", ms: 1.5, error: "KeyError"},
        {at: "2026-01-01T10:00:01Z", provider: "postmark", status: "delivered", mailbox: "Blog::SupportMailbox", ms: 30.1, error: nil},
      ],
    }
    second = 5
    show = ->(section : String) do
      second += 1
      screen.update(MCE::Telemetry.new(JSON.parse(%({"v": 1, "at": "2026-01-01T10:00:#{second.to_s.rjust(2, '0')}Z", "dashboard": {"features": {"mailbox": "enabled"}, "mailbox": #{section}}}))))
      mission_frame(screen, 220, 50).to_text
    end
    text = show.call(mailbox.to_json)
    text.should contain "Mailbox · enabled"
    text.should contain "Bounced"
    text.should match(/10:00:05 failed +relay · no route · 0\.4 ms/)
    text.should match(/10:00:01 delivered +postmark · Blog::SupportMailbox · 30\.1 ms/)
    text.should contain "mailbox   Blog::SupportMailbox"
    text.should_not contain "hint"
    [{100, 30}, {80, 24}].each { |width, height| mission_frame(screen, width, height).to_text.should contain "Mailbox" }

    text = show.call(mailbox.merge({queued: false, late: 3, counts: {pending: 3}, recent: [] of String}).to_json)
    text.should contain "hint      3 mails wait and no job processes them"
    text.should contain "azu generate joobq"
    text = show.call(mailbox.merge({late: 3, counts: {pending: 3}, recent: [] of String}).to_json)
    text.should contain "hint      3 mails wait: is azu jobs:worker running?"
    text = show.call(mailbox.merge({routes: 0, mailboxes: [] of String, recent: [] of String}).to_json)
    text.should contain "hint      the app has no routes"
  end

  it "reads a malformed mailbox section as missing fields" do
    data = JSON.parse(%({"recent": [3, {"status": 5}], "mailboxes": [null, 4], "routes": "x", "queued": "yes", "counts": [1], "late": "x"}))
    AzuCLI::DevServer::MailboxTab.items(data).size.should eq 1
    AzuCLI::DevServer::MailboxTab.items(nil).should be_empty
  end

  it "reads a malformed storage section as missing fields" do
    data = JSON.parse(%({"recent": [3, {"operation": 5, "bytes": "x"}], "services": [null, {"main": "yes"}], "tools": [1, {"program": 2}], "uploaded_bytes": "x"}))
    AzuCLI::DevServer::StorageTab.items(data).size.should eq 3
    AzuCLI::DevServer::StorageTab.items(nil).should be_empty
    AzuCLI::DevServer::StorageTab.bytes(data, "uploaded_bytes").should eq "—"
  end

  it "reads a malformed mail or flag row as missing fields" do
    data = JSON.parse(%({"recent": [3, {"name": 5}], "registered": ["x"], "list": [null, {"active": "yes"}]}))
    AzuCLI::DevServer::MailersTab.items(data).size.should eq 1
    AzuCLI::DevServer::FeaturesTab.items(data).map(&.label).should eq ["?   — · —"]
    AzuCLI::DevServer::RunsTab.items(data).map(&.label).should eq ["—          — · -"]
  end
end
