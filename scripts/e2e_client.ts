// Uses the client `azu generate client` wrote for the Post scaffold of an API project, against the running app.
// scripts/e2e_generated_app.sh compiles it with tsc and runs it with node: E2E_URL=http://127.0.0.1:PORT node use.ts
import { ApiError, __CLIENT__, ValidationError } from "./client.ts";

declare const process: { env: Record<string, string | undefined> };

const api = new __CLIENT__({ baseUrl: process.env["E2E_URL"] ?? "" });

function check(what: string, passed: boolean): void {
  if (!passed) throw new Error(`the generated client: ${what}`);
  console.log(`ok: client: ${what}`);
}

async function caught(run: () => Promise<unknown>): Promise<unknown> {
  try {
    await run();
  } catch (error) {
    return error;
  }
  return undefined;
}

const post = await api.posts.create({ title: "Typed", body: "From the client" });
const id = post.id ?? 0;
check("create returns the post", id > 0 && post.title === "Typed" && post.published === false);
// A cast, for an azu release that does not describe lists yet.
const posts = (await api.posts.index()) as Array<{ id?: number | null }>;
check("index lists it", posts.some((one) => one.id === id));
const updated = await api.posts.update({ id, title: "Changed" });
check("update changes what it is given", updated.title === "Changed" && updated.body === "From the client");

const invalid = await caught(() => api.posts.create({ title: "", body: "x" }));
check("a broken rule is a ValidationError with the field", invalid instanceof ValidationError && (invalid.errors["title"]?.length ?? 0) > 0);
check("destroy returns nothing", (await api.posts.destroy({ id })) === undefined);
const missing = await caught(() => api.posts.show({ id }));
check("a missing post is an ApiError", missing instanceof ApiError && missing.status === 404);

// @ts-expect-error the id is required
void (() => api.posts.show({}));
// @ts-expect-error a title is a string
void (() => api.posts.create({ title: 1, body: "x" }));
