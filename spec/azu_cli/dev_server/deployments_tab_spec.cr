require "../../spec_helper"
require "../../../src/azu_cli/dev_server/mission_control"
require "../../../src/azu_cli/dev_server/telemetry"
require "../../../src/azu_cli/dev_server/snapshot_export"

private alias UI = AzuCLI::UI
private alias Telemetry = AzuCLI::DevServer::Events::Telemetry
private alias Server = AzuCLI::DevServer::TelemetryServer

private DEPLOY = {v: 1, stream: "deploy", deploy: {service: "shop", serving: "261230-100000-aaaa", recent: [
  {id: "261230-110000-bbbb", kind: "deploy", version: "4f2c1aa", status: "waiting", at: 1_767_261_600_000_i64, reason: nil,
   steps: [{id: "boot", targets: [{host: "web1", progress: "done", error: nil}, {host: "web2", progress: "failed", error: "no space left"}]}],
   lines: ["boot web2 | no space left"]},
  {id: "261230-100000-aaaa", kind: "rollback", version: "09ab3cd", status: "completed", at: 1_767_261_000_000_i64, reason: nil, steps: [] of String},
]}}

private def screen(read_only = false)
  AzuCLI::DevServer::MissionControl.new(AzuCLI::DevServer::Hud.new("shop", "4000", "development", ""), "shop", true, read_only: read_only)
end

private def draw(screen) : String
  frame = UI::Frame.new(160, 60, UI::StyleTable.new(UI::Theme.new(UI::ColorDepth::TrueColor)))
  screen.view(frame)
  frame.to_text
end

private def press(screen, char : Char)
  screen.update(UI::Key.new(UI::KeyCode::Char, char))
end

describe AzuCLI::DevServer::DeploymentsTab do
  it "shows each deploy with its steps per server, its output and what a person has to run" do
    screen = screen()
    screen.update(Telemetry.new(JSON.parse(DEPLOY.to_json)))
    press(screen, 'P')
    text = draw(screen)
    text.should contain "connected · Deployments"
    text.should contain "waiting      deploy 261230-110000-bbbb"
    text.should contain "completed    rollback 261230-100000-aaaa"
    text.should contain "flint promote 261230-110000-bbbb"
    text.should match /✓ boot\s+web1  done/
    text.should match /✗ boot\s+web2  failed/
    text.should contain "boot web2 | no space left"
  end

  it "says how to go on with a deploy that stopped" do
    tab = AzuCLI::DevServer::DeploymentsTab.new
    tab.update(JSON.parse(%({"deploy":{"recent":[{"id":"x","status":"undoing"}]}})), Time.instant)
    tab.items.first.details.should contain "  flint deploy --resume x"
  end

  it "leaves the app's own snapshot alone" do
    screen = screen()
    screen.update(Telemetry.new(JSON.parse(%({"v":1,"at":"1","requests":{"recent":[{"at":"12:00","method":"GET","path":"/orders","status":200}]}}))))
    screen.update(Telemetry.new(JSON.parse(DEPLOY.to_json)))
    press(screen, 'l')
    draw(screen).should contain "/orders"
  end

  it "is in the sidebar only when the app sends deploys, and never in a production connection" do
    screen = screen()
    draw(screen).should_not contain "Deploys"
    press(screen, 'P')
    draw(screen).should contain "flint/dev"
    screen.update(Telemetry.new(JSON.parse(DEPLOY.to_json)))
    press(screen, '1')
    screen.tab.dashboard?.should be_true
    draw(screen).should match /Deploys +\[P\]/

    remote = screen(read_only: true)
    press(remote, 'P')
    remote.tab.deployments?.should be_false
  end

  it "accepts the stream at the socket and refuses a malformed one" do
    Server.valid_snapshot?(JSON.parse(DEPLOY.to_json)).should be_true
    Server.valid_snapshot?(JSON.parse(%({"v":1,"stream":"deploy"}))).should be_false
    Server.valid_snapshot?(JSON.parse(%({"v":1,"stream":"deploy","deploy":{"recent":[1]}}))).should be_false
    Server.valid_snapshot?(JSON.parse(%({"v":1,"stream":"other","other":{}}))).should be_false
  end

  it "reads a row with fields missing or of another type" do
    tab = AzuCLI::DevServer::DeploymentsTab.new
    tab.update(JSON.parse(%({"deploy":{"recent":[{"id":5,"steps":[3,{"targets":[{}]}],"lines":[1]}]}})), Time.instant)
    tab.items.size.should eq 1
  end

  it "is not written to a snapshot file" do
    directory = File.tempname("azu-export")
    path = File.join(directory, "snapshot.json")
    export = AzuCLI::DevServer::SnapshotExport.new(path)
    export.write(JSON.parse(%({"v":1,"requests":{"recent":[]}})))
    export.write(JSON.parse(DEPLOY.to_json))
    File.read(path).should_not contain "deploy"
  ensure
    FileUtils.rm_rf(directory) if directory
  end
end
