require "../../spec_helper"
require "../../../src/azu_cli/dev_server/mission_control"
require "../../../src/azu_cli/dev_server/telemetry"

private alias UI = AzuCLI::UI
private alias Telemetry = AzuCLI::DevServer::Events::Telemetry

private def span(source : String, name : String, start : Float64, ms : Float64, depth = 0, failed = false, repeated = false)
  {source: source, name: name, start: start, ms: ms, depth: depth, failed: failed, repeated: repeated}
end

private TRACES = [
  {id: "2", kind: "job", at: "10:00:01", method: "JOB", path: "mail", endpoint: "WelcomeJob", request_id: "req-1", status: nil,
   ms: 3.0, end_ms: 3.0, failed: true, operations: 0, spans: [] of String},
  {id: "1", kind: "request", at: "10:00:00", method: "GET", path: "/posts", endpoint: "Posts::IndexEndpoint", request_id: "req-1",
   status: 200, ms: 24.0, end_ms: 24.0, failed: false, operations: 5,
   spans: [span("transaction", "committed", 0.0, 6.0), span("sql", "SELECT posts", 1.0, 1.0, 1, repeated: true),
           span("http", "GET api.example.com", 12.0, 12.0, failed: true)]},
]

private def draw(traces, &) : String
  screen = AzuCLI::DevServer::MissionControl.new(AzuCLI::DevServer::Hud.new("shop", "4000", "development", ""), "shop", true)
  screen.update(Telemetry.new(JSON.parse({v: 1, traces: traces, dashboard: {tracing: {slowest: [] of String}}}.to_json)))
  screen.update(UI::Key.new(UI::KeyCode::Char, '3'))
  yield screen
  frame = UI::Frame.new(200, 60, UI::StyleTable.new(UI::Theme.new(UI::ColorDepth::TrueColor)))
  screen.view(frame)
  frame.to_text
end

describe AzuCLI::DevServer::TracesTab do
  it "lists the requests and jobs, and draws what the selected one did" do
    text = draw(TRACES) { |screen| screen.update(UI::Key.new(UI::KeyCode::Down)) }
    text.should contain "JOB WelcomeJob  failed  3.0ms"
    text.should contain "GET /posts  200  24.0ms  N+1"
    text.should contain "Endpoint: Posts::IndexEndpoint"
    text.should contain "██████··················      6.0ms txn   committed"
    text.should contain "·█······················      1.0ms SQL     SELECT posts N+1"
    text.should contain "············████████████     12.0ms HTTP  GET api.example.com ✗"
    text.should contain "2 more in the browser's dashboard"
  end

  it "says when nothing was recorded, and reads an app without traces" do
    draw(TRACES) { }.should contain "No query, cache read, mail or call was recorded"
    draw(nil) { }.should_not contain "WelcomeJob"
  end

  it "keeps a bar in its lane whatever the app reports" do
    [{0.0, 0.0, 0.0}, {-5.0, 3.0, 2.0}, {99.0, 99.0, 10.0}, {0.0, 1e300, 1e-300}].each do |start, took, total|
      traces = [{id: "1", kind: "request", ms: total, end_ms: total, spans: [span("sql", "x", start, took)]}]
      AzuCLI::DevServer::TracesTab.items(JSON.parse({traces: traces}.to_json)).first.details.find!(&.includes?("SQL"))
        .partition(' ').first.size.should eq AzuCLI::DevServer::TracesTab::LANE
    end
    AzuCLI::DevServer::TracesTab.items(JSON.parse(%({"traces":[1,{"spans":"no"},{"spans":[2]}]}))).size.should eq 2
  end
end
