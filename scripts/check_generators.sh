#!/bin/sh
# Compile every public generator together and execute paths Crystal lazily checks.
# Each run owns a temporary SQLite project; no external database is mutated.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
AZU_BIN=${AZU_BIN:-$ROOT/bin/azu}
TYPE=${1:-web}
WORK=$(mktemp -d)
trap 'if [ "${KEEP_TMP:-0}" = 1 ]; then echo "kept $WORK"; else rm -rf "$WORK"; fi' EXIT
cd "$WORK"
"$AZU_BIN" new generator_matrix --yes --author Test --email test@example.com --type "$TYPE" --db sqlite --no-git --no-docker --ci None
cd generator_matrix
# A pristine project must compile before generators populate optional directories.
crystal build src/server.cr --no-codegen --error-trace
# CHECK_AZU_BRANCH pins the project's azu to a branch, to check generators against an azu that is not released yet.
if [ -n "${CHECK_AZU_BRANCH:-}" ]; then
  awk -v ref="$CHECK_AZU_BRANCH" '/^    github: azutoolkit\/azu$/ { print; print "    branch: " ref; skip = 1; next } skip && /^    version:/ { skip = 0; next } { skip = 0; print }' shard.yml >shard.yml.new && mv shard.yml.new shard.yml
  grep -q "branch: $CHECK_AZU_BRANCH" shard.yml || { echo "could not pin azu to $CHECK_AZU_BRANCH" >&2; exit 1; }
fi
shards install
# The azu a new project requires must have what the mailer, feature, policy, ai, run and mcp_tool generators build
# on: a project as generated takes them all. Only an azu pinned by hand (CHECK_AZU_BRANCH) may lack them, and then they must refuse.
if [ -z "${CHECK_AZU_BRANCH:-}" ]; then
  for module in mail/mail.cr features/features.cr policy.cr ai/ai.cr runs/runs.cr mcp/mcp.cr handler/agent_gate.cr app_tasks.cr mailbox/cql/router.cr; do
    [ -f "lib/azu/src/azu/$module" ] || { echo "the azu a new project installs has no azu/${module%/*}: raise Project::AZU_VERSION" >&2; exit 1; }
  done
fi
"$AZU_BIN" generate joobq --force
"$AZU_BIN" session:setup --force
"$AZU_BIN" generate scaffold Post title:string body:text
"$AZU_BIN" generate model Audit code:string
"$AZU_BIN" generate scaffold Ticket owner:string code:uuid
"$AZU_BIN" generate endpoint Post index --force
"$AZU_BIN" generate service Post title:string body:text --force
"$AZU_BIN" generate request Post create title:string body:text --force
"$AZU_BIN" generate response Post show title:string body:text --force
"$AZU_BIN" generate page Post index title:string body:text --force
"$AZU_BIN" generate template Post index title:string body:text --force
"$AZU_BIN" generate migration AddAuditIndex
"$AZU_BIN" generate data:migration BackfillAudit
"$AZU_BIN" generate seed Audit --env test
"$AZU_BIN" generate component Counter count:int32 today:date
"$AZU_BIN" generate validator AuditRecord --record Audit
# Every middleware type is compiled, and driven below.
"$AZU_BIN" generate middleware Trace --type logging
"$AZU_BIN" generate middleware Api --type authentication
"$AZU_BIN" generate middleware Gate --type authorization
"$AZU_BIN" generate middleware Origins --type cors
"$AZU_BIN" generate middleware Limit --type rate_limiting
"$AZU_BIN" generate middleware Plain --type custom
refused() {
  status=0
  "$AZU_BIN" generate "$@" >/dev/null 2>&1 || status=$?
  if [ "$status" != 2 ]; then
    echo "azu generate $* must be a usage error (exit code 2), was $status" >&2
    exit 1
  fi
}
refused middleware Trace --type loging
refused middleware bad_name
refused component '../Evil'
refused validator Audit --record 'User; exit'
refused mailer Notify 'Welcome-Back'
refused migration BackfillThings name:string
refused policy Vilain
refused policy Post 'Update'
refused policy Post update --owner vil_id
refused ai Post
refused ai Vil level:uuid
refused run Vil confirm:approval
refused run Vil 'Bad step'
refused mcp_tool Vil query
refused mcp_tool Vil class:string
if [ -n "$(find src -name '*vil*' -o -name '*loging*')" ]; then
  echo "a refused generator wrote files" >&2
  exit 1
fi
# Column and index migrations, and the field types beyond string.
"$AZU_BIN" generate migration add_slug_to_posts slug:string
"$AZU_BIN" generate migration add_index_to_posts slug:string
"$AZU_BIN" generate model Event ref:uuid payload:json day:date note:text happened_at:time
"$AZU_BIN" generate channel Chat
"$AZU_BIN" generate job Cleanup id:int64
# The mailer generator builds on azu/mail. With an azu that has none it must refuse, and write nothing.
if [ -f lib/azu/src/azu/mail/mail.cr ]; then
  "$AZU_BIN" generate mailer Notification welcome password_reset
  crystal tool format --check src/mailers spec/mailers src/initializers/mail.cr
  crystal spec spec/mailers
  # Previews need an azu that has them; with an older one the generator leaves them out.
  if [ -f lib/azu/src/azu/mail/preview.cr ]; then
    "$AZU_BIN" mail:preview | grep -qx "NotificationMailer#password_reset" || { echo "mail:preview does not list the generated preview" >&2; exit 1; }
    "$AZU_BIN" mail:preview 'NotificationMailer#welcome' --part html --output preview.html
    grep -q "<h1>Welcome</h1>" preview.html && grep -q "<!doctype html>" preview.html || { echo "mail:preview did not write the mail in its layout" >&2; exit 1; }
  else
    [ ! -e src/mailers/previews ] || { echo "a preview was generated for an azu without previews" >&2; exit 1; }
  fi
else
  if "$AZU_BIN" generate mailer Notification welcome >mailer.out 2>&1; then echo "the mailer generator accepted an azu without azu/mail" >&2; exit 1; fi
  grep -q "shards update azu" mailer.out || { echo "the mailer generator did not say how to get azu/mail" >&2; cat mailer.out >&2; exit 1; }
  [ ! -e src/mailers/notification_mailer.cr ] || { echo "the refused mailer generator wrote files" >&2; exit 1; }
fi
# A task: the app loads it, its program and `azu task` run it, and a wrong call is exit code 2.
if [ -f lib/azu/src/azu/app_tasks.cr ]; then
  "$AZU_BIN" generate task users:seed count
  "$AZU_BIN" task | grep -q "users:seed \[count\]" || { echo "azu task does not list the generated task" >&2; exit 1; }
  "$AZU_BIN" task users:seed 3 | grep -q 'count="3"' || { echo "azu task did not run the generated task" >&2; exit 1; }
  code=0; "$AZU_BIN" task users:sed >/dev/null 2>&1 || code=$?
  [ "$code" = 2 ] || { echo "azu task answered $code for a task that is not there" >&2; exit 1; }
  crystal build --no-codegen src/tasks.cr
else
  if "$AZU_BIN" generate task users:seed >task.out 2>&1; then echo "the task generator accepted an azu without app tasks" >&2; exit 1; fi
  grep -q "shards update azu" task.out || { echo "the task generator did not say how to get tasks" >&2; exit 1; }
fi

# The same for the feature generator and azu/features.
if [ -f lib/azu/src/azu/features/features.cr ]; then
  "$AZU_BIN" generate feature new_checkout --percentage 10
  grep -q "new_checkout" src/initializers/features.cr || { echo "the feature generator defined no flag" >&2; exit 1; }
else
  if "$AZU_BIN" generate feature new_checkout >feature.out 2>&1; then echo "the feature generator accepted an azu without azu/features" >&2; exit 1; fi
  grep -q "shards update azu" feature.out || { echo "the feature generator did not say how to get azu/features" >&2; cat feature.out >&2; exit 1; }
  [ ! -e src/initializers/features.cr ] || { echo "the refused feature generator wrote files" >&2; exit 1; }
fi
# Uploaded files: the installer and the attachment fields need azu/storage/cql.
if [ -f lib/azu/src/azu/storage/cql.cr ]; then
  if "$AZU_BIN" generate model Early cover:attachment >storage.out 2>&1; then echo "an attachment was accepted before azu storage:install" >&2; exit 1; fi
  grep -q "azu storage:install" storage.out || { echo "the refusal did not name azu storage:install" >&2; cat storage.out >&2; exit 1; }
  "$AZU_BIN" storage:install >storage.out
  if grep -qF "$(sed -n 's/^STORAGE_SECRET=//p' .env)" storage.out .env.example; then echo "the storage secret left .env" >&2; exit 1; fi
  "$AZU_BIN" generate scaffold Album title:string cover:attachment photos:attachments
  if [ "$TYPE" = web ] && [ -f lib/azu/src/azu/storage/cql/direct_upload.cr ]; then
    "$AZU_BIN" generate scaffold Document title:string cover:attachment --direct-uploads
  fi
  for module in variants previews analysis; do
    if [ -f "lib/azu/src/azu/storage/$module.cr" ]; then "$AZU_BIN" storage:install --with "$module"; fi
  done
  crystal tool format --check src/services src/responses src/endpoints src/initializers/storage.cr src/db/migrations
else
  if "$AZU_BIN" storage:install >storage.out 2>&1; then echo "storage:install accepted an azu without azu/storage/cql" >&2; exit 1; fi
  grep -q "shards update azu" storage.out || { echo "storage:install did not say how to get azu/storage/cql" >&2; cat storage.out >&2; exit 1; }
  [ ! -e src/initializers/storage.cr ] || { echo "the refused storage:install wrote files" >&2; exit 1; }
fi
# Inbound mail: the installer, and the mailbox generator, which needs it.
if [ -f lib/azu/src/azu/mailbox/cql/router.cr ]; then
  if "$AZU_BIN" generate mailbox Support >mailbox.out 2>&1; then echo "a mailbox was generated before azu mailbox:install" >&2; exit 1; fi
  grep -q "azu mailbox:install" mailbox.out || { echo "the refusal did not name azu mailbox:install" >&2; cat mailbox.out >&2; exit 1; }
  "$AZU_BIN" mailbox:install >mailbox.out
  if grep -qF "$(sed -n 's/^MAILBOX_RELAY_PASSWORD=//p' .env)" mailbox.out .env.example; then echo "the mailbox password left .env" >&2; exit 1; fi
  "$AZU_BIN" generate mailbox Support support@example.com help@example.com
  "$AZU_BIN" generate mailbox OrderReply
  refused mailbox Second support@example.com
  crystal tool format --check src/mailboxes spec/mailboxes spec/support src/initializers/mailbox.cr src/worker.cr src/db/migrations
  crystal spec spec/mailboxes
else
  if "$AZU_BIN" mailbox:install >mailbox.out 2>&1; then echo "mailbox:install accepted an azu that cannot route mail" >&2; exit 1; fi
  grep -q "shards update azu" mailbox.out || { echo "mailbox:install did not say how to get azu/mailbox" >&2; cat mailbox.out >&2; exit 1; }
  [ ! -e src/initializers/mailbox.cr ] || { echo "the refused mailbox:install wrote files" >&2; exit 1; }
fi
"$AZU_BIN" generate api_resource Product name:string
"$AZU_BIN" openapi:generate "$ROOT/spec/fixtures/generators/openapi.yaml"
crystal tool format --check src/models src/endpoints src/requests src/pages
# Auth requires its own session payload; session:setup is checked separately first.
crystal build src/server.cr --no-codegen --error-trace
if [ "$TYPE" = web ]; then
  "$AZU_BIN" generate spark Counter count:int32 ratio:float32 total:int64 score:float64 enabled:bool title:string --page
  "$AZU_BIN" generate spark:scaffold Inventory label:string price:float64 enabled:bool
  rm src/initializers/session.cr
  "$AZU_BIN" generate auth
else
  if "$AZU_BIN" generate spark Counter --page; then
    echo "Spark must reject API-only projects" >&2
    exit 1
  fi
  if "$AZU_BIN" generate auth; then
    echo "API session authentication must be rejected explicitly" >&2
    exit 1
  fi
fi
# What agents and models use: who may do what with a record, a question to a model, a durable run, tools.
"$AZU_BIN" generate policy Post update destroy
"$AZU_BIN" generate policy Event
"$AZU_BIN" generate ai TicketTriage severity:int32 summary:string
"$AZU_BIN" generate ai ReleaseNotes
"$AZU_BIN" generate run Refund prepare confirm:approval issue
"$AZU_BIN" generate run Cleanup sweep
"$AZU_BIN" generate mcp_tool SearchPosts query:string --read-only | tee tool.out
"$AZU_BIN" generate mcp_tool CreateNote title:string urgent:bool >>tool.out
token=$(sed -n 's/^AGENT_TOKEN=//p' .env)
[ "${#token}" -ge 32 ] || { echo "the mcp_tool generator wrote no agent token to .env" >&2; exit 1; }
if grep -qF "$token" tool.out .env.example || grep -rqF "$token" src spec; then echo "the agent token left .env" >&2; exit 1; fi
[ "$(grep -c 'AgentAccess\.' src/generator_matrix.cr)" = 2 ] || { echo "the agent handlers must be in the app once" >&2; exit 1; }
[ "$(grep -c 'Azu::Runs.worker' src/worker.cr)" = 1 ] || { echo "the runs worker must be started once" >&2; exit 1; }
crystal tool format --check src/policies src/ai src/runs src/initializers src/*/agent_tools src/worker.cr src/generator_matrix.cr spec/policies spec/ai spec/runs spec/agent_tools
crystal build src/server.cr --no-codegen --error-trace
crystal build src/worker.cr --no-codegen --error-trace
cat > verify_generators.cr <<'CR'
require "./src/generator_matrix"
require "azu/testing"
require "./src/db/migrations/**"
require "./src/db/data_migrations/**"
require "./src/db/seeds/test/**"
invoice = Invoice.new(name: "Example", display_name: "Visible")
raise "OpenAPI JSON field names" unless JSON.parse(invoice.to_json)["displayName"].as_s == "Visible"
contract = Invoices::InvoicesCreateRequest.from_json(%({"name":"Example","displayName":"Visible"}))
raise "OpenAPI request field names" unless contract.display_name == "Visible"
raise "OpenAPI route parameters" unless File.read("src/endpoints/invoices/invoices_show_endpoint.cr").includes?(%(get "/invoices/:id"))
begin
  Invoices::InvoicesShowEndpoint.new.call
  raise "OpenAPI endpoint must require an application implementation"
rescue ex : Azu::Response::Error
  raise "OpenAPI stub status" unless ex.status_code == 501
end
raise "OpenAPI object response" unless Invoices::InvoicesShowPage.new(name: "Example").render_json.includes?("Example")
raise "OpenAPI created response" unless Invoices::InvoicesCreatePage.new(name: "Created").render_json.includes?("Created")
raise "OpenAPI array response" unless JSON.parse(Invoices::InvoicesIndexPage.new([invoice]).render_json).as_a.size == 1
{% if @top_level.has_constant?("NotificationMailer") %}
  Azu::Mail.clear_deliveries
  message = NotificationMailer.new.password_reset("recipient@example.test")
  raise "wrong subject" unless message.subject == "Password reset"
  raise "no html body" unless message.html.to_s.includes?("recipient@example.test")
  raise "no text body" unless message.text.to_s.starts_with?("Password reset")
  message.from = Azu::Mail::Address.parse("App <noreply@example.test>")
  message.deliver
  raise "message not delivered" unless Azu::Mail.deliveries.size == 1
{% end %}
raise "validator contract" unless AuditRecordValidator.new(Audit.new(code: "example")).valid?.empty?
component = CounterComponent.new(1, Time.utc)
component.content

# Every middleware type, mounted in one chain and driven on its own.
chain = [TraceMiddleware.new, OriginsMiddleware.new(["https://app.example"]), LimitMiddleware.new,
         ApiMiddleware.new("check-generators-token"), GateMiddleware.new, PlainMiddleware.new] of HTTP::Handler
HTTP::Server.build_middleware(chain)

def answer(handler : HTTP::Handler, path : String, headers = HTTP::Headers.new, method = "GET")
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  handler.next = ->(context : HTTP::Server::Context) { context.response.print "next"; nil }
  handler.call(HTTP::Server::Context.new(HTTP::Request.new(method, path, headers), response))
  response.close
  {response.status_code, response.headers}
end

api = ApiMiddleware.new("check-generators-token")
raise "authentication lets a request without a token through" unless answer(api, "/posts")[0] == 401
raise "authentication lets a wrong token through" unless answer(api, "/posts", HTTP::Headers{"Authorization" => "Bearer wrong"})[0] == 401
raise "authentication refuses the right token" unless answer(api, "/posts", HTTP::Headers{"Authorization" => "Bearer check-generators-token"})[0] == 200
raise "authentication guards /health" unless answer(api, "/health")[0] == 200
raise "a public path covers names that only start like it" unless answer(api, "/healthy")[0] == 401
raise "authorization allows before a rule is written" unless answer(GateMiddleware.new, "/posts")[0] == 403
origins = OriginsMiddleware.new(["https://app.example"])
raise "cors refuses its origin" unless answer(origins, "/", HTTP::Headers{"Origin" => "https://app.example"})[1]["Access-Control-Allow-Origin"]? == "https://app.example"
raise "cors allows another origin" if answer(origins, "/", HTTP::Headers{"Origin" => "https://evil.example"})[1].has_key?("Access-Control-Allow-Origin")
preflight = answer(origins, "/", HTTP::Headers{"Origin" => "https://app.example", "Access-Control-Request-Method" => "POST"}, "OPTIONS")
raise "cors preflight" unless preflight[0] == 204 && preflight[1].has_key?("Access-Control-Allow-Methods")
limit = LimitMiddleware.new
codes = (1..(LimitMiddleware::LIMIT + 1)).map { answer(limit, "/posts")[0] }
raise "rate limiting" unless codes.count(200) == LimitMiddleware::LIMIT && codes.last == 429
raise "logging and custom pass the request on" unless answer(TraceMiddleware.new, "/posts")[0] == 200 && answer(PlainMiddleware.new, "/posts")[0] == 200

# A policy says no until its rules are written, and the app itself (its own handler chain) lets no one use a tool
# without the agent's token.
person = Azu::Auth::Identity.new("1")
policy = GeneratorMatrix::PostPolicy.new(person, Post.new(title: "a", body: "b"))
raise "a policy allows before a rule is written" if policy.update? || policy.destroy?
client = Azu::Testing::Client.new(handlers: GeneratorMatrix.handlers)
list = {jsonrpc: "2.0", id: 1, method: "tools/list"}
raise "the MCP server answers without a token" unless client.post("/mcp", json: list).status_code == 401
raise "the MCP server answers at /mcp/ without a token" unless client.post("/mcp/", json: list).status_code == 401
raise "a tool answers without a token" unless client.get("/agent/search_posts?query=a").status_code == 401
raise "a tool answers without a token" unless client.post("/agent/create_note", json: {title: "a", urgent: true}).status_code == 401
agent = client.as_agent(Azu::Env.secret("AGENT_TOKEN"))
tools = agent.post("/mcp", json: list).json["result"]["tools"].as_a
raise "the tools are not listed" unless tools.map(&.["name"].as_s).sort == ["create_note", "search_posts"]
raise "only the reading tool is read-only" unless tools.map { |tool| {tool["name"].as_s, tool["annotations"]["readOnlyHint"].as_bool} }.to_h == {"create_note" => false, "search_posts" => true}
raise "a tool answers before it is written" unless agent.post("/agent/create_note", json: {title: "a", urgent: true}).status_code == 501
raise "a tool takes arguments that break a rule" unless agent.post("/agent/create_note", json: {title: "", urgent: true}).status_code == 422
puts "Generated messages, validator, component, middleware, policy and tools passed"
CR
CRYSTAL_ENV=test crystal run verify_generators.cr --error-trace

# The generated specs, as they are: no key, no Redis, no agent.
specs="spec/policies spec/ai spec/runs spec/agent_tools"
if [ "$TYPE" = web ]; then specs="$specs spec/components/counter_spark_spec.cr"; fi
# shellcheck disable=SC2086 # one argument per word
crystal spec $specs --error-trace

# From the one AGENT_TOKEN to agents people create: the initializer and the specs of the tools move with it.
if [ "$TYPE" = web ]; then
  "$AZU_BIN" generate agents 2>&1 | tee agents.out
  grep -q "AGENT_TOKEN opens nothing any more" agents.out || { echo "the agents generator did not say that AGENT_TOKEN is out of use" >&2; exit 1; }
  sed -i '/^AGENT_TOKEN=/d' .env .env.example
  "$AZU_BIN" generate mcp_tool CloseNote id:int64
  if grep -rq AGENT_TOKEN src spec .env .env.example; then echo "AGENT_TOKEN is still in use" >&2; exit 1; fi
  [ "$(grep -c 'AgentAccess\.' src/generator_matrix.cr)" = 2 ] || { echo "the agent handlers must be in the app once" >&2; exit 1; }
  if "$AZU_BIN" generate agents >/dev/null 2>&1; then echo "the agents table was generated twice" >&2; exit 1; fi
  crystal tool format --check src/models/agent.cr src/initializers src/*/agents src/*/agent_tools spec/agents spec/agent_tools spec/support
  crystal spec spec/agents spec/agent_tools --error-trace
elif "$AZU_BIN" generate agents; then
  echo "the agents page must be rejected in an API project" >&2
  exit 1
fi
