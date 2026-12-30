/** A value, or a function that gives it for each request. */
export type Credential = string | (() => string | null | undefined | Promise<string | null | undefined>);

export interface ClientOptions {
  /** Where the app is, such as `https://api.example.com`. Default: the page's own origin. */
  baseUrl?: string;
  /** Sent as `Authorization: Bearer <token>`. */
  token?: Credential;
  /**
   * Sent as `X-CSRF-TOKEN` with every request that writes. Default: the page's `csrf-token` meta tag (`csrf_meta()`
   * in the layout), to the page's own origin only. `false` sends none.
   */
  csrf?: Credential | false;
  /** `"include"` also sends cookies to another origin. Default: `"same-origin"`. */
  credentials?: RequestCredentials;
  /** Sent with every request. */
  headers?: HeadersInit;
  /** Used in place of the global `fetch`. */
  fetch?: (url: string, init: RequestInit) => Promise<Response>;
}

export interface RequestOptions {
  signal?: AbortSignal;
  headers?: HeadersInit;
}

/** The app answered with an error, or with something the client was not told to expect. */
export class ApiError extends Error {
  readonly status: number;
  /** The parsed JSON of the answer, or its text. */
  readonly body: unknown;
  readonly headers: Headers;

  constructor(message: string, status: number, body: unknown, headers: Headers) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.body = body;
    this.headers = headers;
  }
}

/** Status 422: the request broke a `validate` rule. */
export class ValidationError extends ApiError {
  /** The messages by field name. */
  readonly errors: Record<string, string[]>;

  constructor(message: string, status: number, body: unknown, headers: Headers) {
    super(message, status, body, headers);
    this.name = "ValidationError";
    this.errors = fieldErrors(body);
  }
}

interface Call {
  expect: "json" | "text" | "nothing" | "anything";
  query?: Record<string, unknown>;
  json?: Record<string, unknown>;
  form?: Record<string, unknown>;
}

async function send<T>(client: ClientOptions, method: string, path: string, call: Call, options: RequestOptions = {}): Promise<T> {
  const query = call.query ? encode(call.query).toString() : "";
  const url = (client.baseUrl ?? "").replace(/\/+$/, "") + path + (query && `?${query}`);
  const headers = new Headers(client.headers);
  headers.set("Accept", call.expect === "json" ? "application/json" : "application/json, */*;q=0.1");
  const token = await credential(client.token);
  if (token) headers.set("Authorization", `Bearer ${token}`);
  if (method !== "GET" && client.csrf !== false) {
    const csrf = client.csrf === undefined ? pageToken(url) : await credential(client.csrf);
    if (csrf) headers.set("X-CSRF-TOKEN", csrf);
  }
  const init: RequestInit = { method, credentials: client.credentials ?? "same-origin" };
  if (call.json) {
    headers.set("Content-Type", "application/json");
    init.body = JSON.stringify(call.json);
  } else if (call.form) {
    init.body = encode(call.form);
  }
  if (options.signal) init.signal = options.signal;
  new Headers(options.headers).forEach((value, name) => headers.set(name, value));
  init.headers = headers;

  const response = await (client.fetch ?? fetch)(url, init);
  const { body, json } = await read(response);
  if (!response.ok) {
    const Problem = response.status === 422 ? ValidationError : ApiError;
    throw new Problem(message(body) ?? `${method} ${path} answered ${response.status}`, response.status, body, response.headers);
  }
  if (call.expect === "json" && !json) {
    const type = response.headers.get("Content-Type") ?? "no body";
    throw new ApiError(`${method} ${path} answered ${type}, not JSON`, response.status, body, response.headers);
  }
  return (call.expect === "nothing" ? undefined : body) as T;
}

async function read(response: Response): Promise<{ body: unknown; json: boolean }> {
  const text = await response.text();
  if (text === "") return { body: undefined, json: false };
  if (/[/+]json\b/.test(response.headers.get("Content-Type") ?? "")) {
    try {
      return { body: JSON.parse(text) as unknown, json: true };
    } catch {
      // not what it says it is: the text is all there is to give
    }
  }
  return { body: text, json: false };
}

async function credential(value: Credential | undefined): Promise<string | null | undefined> {
  return typeof value === "function" ? value() : value;
}

/** The token of the page the client runs in, for a request to the page's own origin. */
function pageToken(url: string): string | undefined {
  if (typeof document === "undefined" || new URL(url, location.href).origin !== location.origin) return undefined;
  return document.querySelector<HTMLMetaElement>('meta[name="csrf-token"], meta[name="_csrf"]')?.content;
}

/** One value in the path. An empty one, or `..`, would make it the address of something else. */
function segment(name: string, value: unknown): string {
  const text = String(value ?? "");
  if (/^\.{0,2}$/.test(text)) throw new TypeError(`${name} cannot be ${JSON.stringify(text)} in a path`);
  return encodeURIComponent(text);
}

/** The way azu reads a query string and a form: a list repeats its name, an object is `name[key]`, null is left out. */
function encode(values: Record<string, unknown>, params = new URLSearchParams(), prefix = ""): URLSearchParams {
  for (const [key, value] of Object.entries(values)) {
    const name = prefix ? `${prefix}[${key}]` : key;
    for (const one of Array.isArray(value) ? (value as unknown[]) : [value]) {
      if (one === null || one === undefined) continue;
      if (isObject(one)) encode(one, params, name);
      else params.append(name, String(one));
    }
  }
  return params;
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** The objects an error may be told in: the body, or what an envelope wraps. */
function layers(body: unknown): Array<Record<string, unknown>> {
  return isObject(body) ? [body, ...Object.values(body).filter(isObject)] : [];
}

function message(body: unknown): string | undefined {
  for (const layer of layers(body)) {
    for (const key of ["detail", "Detail", "message", "title", "Title"]) {
      const text = layer[key];
      if (typeof text === "string" && text !== "") return text;
    }
  }
  return undefined;
}

function fieldErrors(body: unknown): Record<string, string[]> {
  for (const layer of layers(body)) {
    const found = layer["errors"] ?? layer["FieldErrors"] ?? layer["details"];
    if (!isObject(found)) continue;
    return Object.fromEntries(Object.entries(found).map(([field, texts]) => [field, (Array.isArray(texts) ? texts : [texts]).map(String)]));
  }
  return {};
}
