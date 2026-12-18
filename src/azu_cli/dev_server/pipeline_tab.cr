require "../ui"
require "./diagnostic_tabs"

module AzuCLI::DevServer
  # The app's handler chain as a flowchart, from the snapshot's `dashboard.pipeline` (sent by azu releases after 1.6): the request
  # goes down from the client through each handler to the router and the endpoint, and the response comes back up
  # through the same handlers. Pure: rows of text, drawn by `MissionControl` in a scrollable card.
  module PipelineTab
    NEEDS_AZU = "This app's azu does not send its pipeline: update azu (shards update azu)"
    NONE      = "The app registered no handlers: start it with MyApp.start [handlers]"
    LIMIT     = 100

    record Step, name : String, note : String?, edge : Bool = false

    # The handlers of a snapshot section, in execution order; nil when the app's azu does not send them.
    def self.handlers(section : JSON::Any?) : Array(Step)?
      list = DiagnosticData.field(section, "handlers").try(&.as_a?)
      return unless list
      list.first(LIMIT).compact_map do |row|
        name = DiagnosticData.field(row, "name").try(&.as_s?)
        next unless name
        Step.new(name[0, 256], DiagnosticData.field(row, "note").try(&.as_s?).try(&.[0, 256]))
      end
    end

    # The message shown instead of a chart, or nil when there is a chain to draw.
    def self.empty_message(section : JSON::Any?) : String?
      steps = handlers(section)
      return NEEDS_AZU unless steps
      NONE if steps.empty?
    end

    # The flowchart, `width` columns wide at most: one box per step, a down arrow (request) and an up arrow
    # (response) between two boxes.
    def self.lines(steps : Array(Step), width : Int32, glyphs : UI::Glyphs) : Array(String)
      ascii = glyphs == UI::Glyphs::ASCII
      box = Math.min(width, 80)
      return [] of String if box < 12
      inner = box - 4
      chain = [Step.new("Request", "from the client", true)] + steps +
              [Step.new("Router", "finds the route for the method and path", true),
               Step.new("Endpoint", "builds the response", true)]
      top = "#{glyphs.top_left}#{glyphs.horizontal.to_s * (box - 2)}#{glyphs.top_right}"
      bottom = "#{glyphs.bottom_left}#{glyphs.horizontal.to_s * (box - 2)}#{glyphs.bottom_right}"
      down, up = ascii ? {'v', '^'} : {'↓', '↑'}
      link = (" " * (box // 4) + "#{down} request").ljust(box * 5 // 8) + "#{up} response"
      rows = [] of String
      number = 0
      chain.each_with_index do |step, index|
        rows << UI::Width.truncate(link, box) unless index.zero?
        rows << top
        label = step.edge ? step.name : "#{number += 1}  #{step.name}"
        rows << framed(label, inner, glyphs)
        step.note.try { |note| rows << framed("#{step.edge ? "" : " " * (number.to_s.size + 2)}#{note}", inner, glyphs) }
        rows << bottom
      end
      rows
    end

    # The same chain as Mermaid source, to paste into a document or a Mermaid viewer: solid edges are the request,
    # dotted ones the response.
    def self.mermaid(steps : Array(Step)) : Array(String)
      ids = steps.map_with_index { |_, index| "h#{index + 1}" } + ["router", "endpoint"]
      rows = ["flowchart TD", %(  client(["Client"]))]
      steps.each_with_index do |step, index|
        label = "#{index + 1} · #{mermaid_text(step.name)}"
        step.note.try { |note| label += "<br/>#{mermaid_text(note)}" }
        rows << %(  h#{index + 1}["#{label}"])
      end
      rows << %(  router{{"Router"}}) << %(  endpoint(["Endpoint"]))
      rows << "  client ==>|request| #{ids.join(" ==> ")}"
      rows << "  #{ids.reverse.join(" -.-> ")} -.->|response| client"
    end

    private def self.mermaid_text(text : String) : String
      text.gsub({'&' => "#amp;", '<' => "#lt;", '>' => "#gt;", '"' => "#quot;", '`' => "#96;", '\n' => " "})
    end

    private def self.framed(text : String, inner : Int32, glyphs : UI::Glyphs) : String
      fitted = UI::Width.of(text) > inner ? UI::Width.truncate(text, inner) : text
      "#{glyphs.vertical} #{UI::Width.pad(fitted, inner)} #{glyphs.vertical}"
    end
  end
end
