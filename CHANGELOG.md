# Changelog

Road follows [Semantic Versioning](https://semver.org). The version lives in
`lib/road/version.rb` as `Road::VERSION`. Before 1.0.0 a minor release may break the
app-facing API; from 1.0.0 only a major release may.

## [Unreleased]

Breaking: route blocks now take only the path captures and call helpers without a
receiver (`get "/posts/:id" do |id| html ... end`); see [docs/road-api.md](docs/road-api.md).

- Helpers: `params` (path, form and query merged), `query`, `form`, `body`, `json_body`,
  `header`, `cookie`/`cookies`, `path`, `request_method`; `text`, `html`, `json` (encodes a
  Hash or Array), `status`, `content_type`, `set_header`, `set_cookie`, `delete_cookie`;
  `req` and `res` for the objects themselves.
- `halt`, `redirect` (halts) and `not_found!`, through `Road::Halt`.
- `before`/`after` filters scoped by path prefix, `not_found` and `error` handlers.
- `default_headers "x-frame-options" => "DENY"`: headers on every response, 404/405/500 included; a route can overwrite them.
- `log_requests`: opt-in `GET /posts/1 200 0.215ms` line per request on stdout.
- `cors origins: [...]` (`lib/road/cors.rb`): preflight answers and `access-control-*` headers, in place of rack-cors.
- Roda `json` semantics: a route, `not_found` or `error` block returning a Hash or Array
  answers it as JSON, and `halt 404, {error: "..."}` takes a Hash or Array body.
- `host` and `ip` (Rack's `request.ip` rules over `X-Forwarded-For` / `X-Real-IP`).
- Multipart form uploads: `upload(name)` / `uploads` give `Road::Upload`; text fields join
  `form` and `params`. `Road::Server` takes `MAX_BODY` from the environment.
- `bin/road-build ENTRY -o OUT`: one app, one native executable, with the pinned Spinel checked.
  App entries take `migrate` or `serve`; the board's unit migrates in `ExecStartPre`.
  [docs/deploy-many-apps.md](docs/deploy-many-apps.md): one binary, unit, port and SQLite per app, with RSS.
- `on "/prefix"` nesting and `mount "/prefix", OtherApp`, resolved at boot.
- HEAD answers from the GET route without a body; more status texts.
- `Road::SQLite`: `column_count`, `column_name`, `column_type`, `float`, `bind_float`, `bind_null`.
- [docs/sequel-on-spinel.md](docs/sequel-on-spinel.md): why Road uses [Spinoff](https://github.com/shogi-dojo/spinoff) instead of Sequel.
- `probes/bench`: Road against Rails, Sinatra, Hanami and Roda ([docs/benchmarks.md](docs/benchmarks.md)).

## [0.1.0] - 2026-12-01

First server PoC (milestone M0, [docs/server-poc.md](docs/server-poc.md)).

- Road core: segment-tree router with `:params` and trailing `*splat`, 404/405 with
  `Allow`, `Request` (params, query, form, headers) and `Response` (html, json, text,
  redirect), `Road.call(env)` for Rack on CRuby.
- `Road::Server`: single-threaded HTTP/1.1 event loop with forked workers, keep-alive,
  pipelining, header/body limits, idle timeout and clean SIGTERM exit.
- Native transport over epoll (Linux) or kqueue (macOS) and raw descriptors through FFI.
- `Road::SQLite`: prepared statements over libsqlite3 through FFI, the sqlite3 gem on CRuby.
- Board example app, k6 load kit, guarded staging deploy and the temporary VPS tooling.
- Static files: `static "/assets", "public"`.
- Precompiled ERB views: `bin/road-views` turns `views/**/*.erb` into one Ruby
  module of view methods; the board example uses it, with `:id(int)` routes.
- Signed cookie sessions (`sessions secret:`, `session`) and CSRF protection
  (`csrf_protection`, `csrf_token`, `csrf_tag`) in `lib/road/session.rb`.
- Typed path segments: `:id(int)` matches digits only and passes an Integer.
- `Road::SQLite` is now Spinoff's SQLite connection, vendored as a submodule in
  `vendor/spinoff`; Road no longer keeps its own copy.
- Verified on Spinel master `b0c011c47` (was `300660eb1`), which fixes `case x when CONST`
  across namespaces.
