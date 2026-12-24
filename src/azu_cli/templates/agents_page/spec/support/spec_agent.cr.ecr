# The one agent the specs know. It takes the place of the agents table, so a spec needs no database:
#
#   client = Azu::Testing::Client.new(handlers: chain).as_agent(SpecAgent::TOKEN)
module SpecAgent
  TOKEN  = Azu::Auth::AgentToken.generate(AgentAccess::PREFIX)
  PERSON = Azu::Auth::Identity.new("1", "person@example.com")
  AGENT  = Azu::Auth::Agent.new("agent-1", "Spec agent", delegator: PERSON)
end

AgentAccess.lookup = ->(digest : String) do
  digest == Azu::Auth::AgentToken.digest(SpecAgent::TOKEN) ? SpecAgent::AGENT.as(Azu::Auth::Agent?) : nil
end
