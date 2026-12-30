require "../../spec_helper"

private def client(paths : String, schemas : String = "{}", root : String = "Blog") : AzuCLI::TypeScript::Client
  AzuCLI::TypeScript::Client.new(JSON.parse(%({"paths": #{paths}, "components": {"schemas": #{schemas}}})), root)
end

private def answering(schema : String, schemas : String = "{}") : AzuCLI::TypeScript::Client
  client(%({"/x": {"get": {"operationId": "Blog.X.ShowEndpoint", "responses": {"200": {"content": {"application/json": {"schema": #{schema}}}}}}}}), schemas)
end

private def result(schema : String, schemas : String = "{}") : String
  answering(schema, schemas).operations.first.result
end

private EMPTY = %("responses": {"204": {"description": "No Content"}})

describe AzuCLI::TypeScript::Client do
  describe "the types" do
    it "maps the schemas azu writes" do
      {
        %({"type": "integer", "format": "int64"})                          => "number",
        %({"type": "boolean"})                                             => "boolean",
        %({"type": ["string", "null"]})                                    => "string | null",
        %({"type": "array", "items": {"type": "string"}})                  => "string[]",
        %({"type": "array", "items": {"enum": ["a", "b\\"c"]}})            => %q(Array<"a" | "b\"c">),
        %({"enum": [1, 2]})                                                => "1 | 2",
        %({"const": "one"})                                                => %("one"),
        %({"anyOf": [{"type": "string"}, {"type": "integer"}]})            => "string | number",
        %({"anyOf": [{"type": "string"}, {}]})                             => "unknown",
        %({"type": "object"})                                              => "Record<string, unknown>",
        %({"type": "object", "additionalProperties": {"type": "integer"}}) => "Record<string, number>",
      }.each { |schema, type| result(schema).should eq(type) }
    end

    it "keeps a union in the value of an enum whole" do
      result(%({"anyOf": [{"enum": ["a | b"]}, {"type": "null"}]})).should eq(%("a | b" | null))
    end

    it "writes a named schema once, without the app's module, and only when something uses it" do
      node = %({"type": "object", "required": ["id"], "properties": {"id": {"type": "integer"}, "parent": {"$ref": "#/components/schemas/Blog.Posts.Node"}}})
      text = answering(%({"$ref": "#/components/schemas/Blog.Posts.Node"}), %({"Blog.Posts.Node": #{node}, "Azu.Error": {"type": "object"}})).to_s

      text.should contain("export interface PostsNode {\n  id: number;\n  parent?: PostsNode | null;\n}\n")
      text.scan("export interface PostsNode ").size.should eq(1)
      text.should_not contain("AzuError")
    end

    it "keeps two schemas apart that would get one name, and away from TypeScript's own" do
      schemas = %({"Blog.Error": {"type": "string"}, "Blog.PostsItem": {"type": "string"}, "Blog.Posts.Item": {"type": "integer"}})
      references = %w(Blog.Error Blog.PostsItem Blog.Posts.Item).map { |id| %({"$ref": "#/components/schemas/#{id}"}) }

      result(%({"anyOf": [#{references.join(", ")}]}), schemas).should eq("ErrorType | PostsItem | PostsItem2")
    end

    it "does not let a description end its comment" do
      schemas = %({"Blog.A": {"type": "object", "properties": {"my-key": {"type": "string", "description": "a */ alert(1)\\nb"}}}})

      answering(%({"$ref": "#/components/schemas/Blog.A"}), schemas).to_s.should contain(%(  /** a * / alert(1) b */\n  "my-key"?: string | null;))
    end
  end

  describe "the methods" do
    it "groups them by the endpoint's namespace" do
      labels = client(<<-JSON).operations.map(&.label)
        {"/a": {"get": {"operationId": "Blog.Admin.Posts.ShowDraftEndpoint", #{EMPTY}}, "put": {"operationId": "Blog.Admin.Posts.ShowDraftEndpoint2", #{EMPTY}}},
         "/b": {"get": {"operationId": "Blog.PostsEndpoint", #{EMPTY}}, "head": {"operationId": "Blog.HeadEndpoint", #{EMPTY}}},
         "/c": {"get": {"operationId": "Blog.Posts.IndexEndpoint", #{EMPTY}}},
         "/d": {"get": {"operationId": "Other.APIKeys", #{EMPTY}}}}
        JSON

      labels.should eq(["adminPosts.showDraft", "adminPosts.showDraft2", "postsEndpoint", "posts.index", "other.apiKeys"])
    end

    it "sends a field where azu reads it: the path, the query or the body" do
      text = client(<<-JSON).to_s
        {"/posts/{id}/tags/{tag}": {
          "get": {"operationId": "Blog.Tags.ShowEndpoint", #{EMPTY},
            "parameters": [{"name": "id", "in": "path", "required": true, "schema": {"type": "integer"}}, {"name": "tag", "in": "path", "required": true, "schema": {"type": "string"}},
                           {"name": "page-size", "in": "query", "schema": {"type": "integer"}}]},
          "put": {"operationId": "Blog.Tags.UpdateEndpoint", #{EMPTY},
            "parameters": [{"name": "id", "in": "path", "required": true, "schema": {"type": "integer"}}, {"name": "tag", "in": "path", "required": true, "schema": {"type": "string"}}],
            "requestBody": {"content": {"application/json": {"schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "integer"}, "name": {"type": "string"}}}}}}}}}
        JSON

      text.should contain(%q(this.#send("GET", "/posts/" + segment("id", input.id) + "/tags/" + segment("tag", input.tag), { expect: "nothing", query: { "page-size": input["page-size"] } }, options)))
      text.should contain(%q({ expect: "nothing", json: { id: input.id, name: input.name } }))
      text.should contain("export interface TagsUpdateInput {\n  id: number;\n  tag: string | number;\n  name?: string | null;\n}")
    end

    it "sends a form when the endpoint reads nothing else" do
      text = client(<<-JSON).to_s
        {"/a": {"post": {"operationId": "Blog.A.CreateEndpoint", #{EMPTY},
          "requestBody": {"content": {"application/x-www-form-urlencoded": {"schema": {"type": "object", "properties": {"name": {"type": "string"}}}}}}}}}
        JSON

      text.should contain("form: { name: input.name }")
      text.should contain("(input: ACreateInput = {}, options?: RequestOptions): Promise<void>")
    end

    it "takes the status the endpoint documents" do
      created = %({"201": {"content": {"application/json": {"schema": {"type": "integer"}}}}, "422": {"content": {"application/json": {"schema": {"type": "string"}}}}})

      client(%({"/a": {"post": {"operationId": "Blog.A.CreateEndpoint", "responses": #{created}}}})).operations.first.result.should eq("number")
    end
  end

  it "answers unknown, and lists the method, when the document has no schema for the response" do
    [%({"content": {"application/json": {"schema": {}}}}), %({"content": {"application/json": {"schema": {"type": "string"}}}}), %({"description": "OK"})].each do |response|
      found = client(%({"/a": {"get": {"operationId": "Blog.A.ShowEndpoint", "responses": {"200": #{response}}}}}))

      found.operations.first.result.should eq("unknown")
      found.untyped.map(&.label).should eq(["a.show"])
    end
    typed = client(%({"/a": {"get": {"operationId": "Blog.A.ShowEndpoint", "responses": {"200": {"content": {"text/plain": {}}}}}, "delete": {"operationId": "Blog.A.DestroyEndpoint", #{EMPTY}}}}))
    typed.operations.map(&.result).should eq(["string", "void"])
    typed.untyped.should be_empty
  end
end
