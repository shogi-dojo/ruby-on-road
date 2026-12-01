# Changelog

Road follows [Semantic Versioning](https://semver.org). The version lives in
`lib/road/version.rb` as `Road::VERSION`. Before 1.0.0 a minor release may break the
app-facing API; from 1.0.0 only a major release may.

## [Unreleased]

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
- Verified on Spinel `300660eb1`.
