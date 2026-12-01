# Ruby on Road

Road is a Ruby web framework that agents drive from the command line. It aims to be as easy as Rails, and as plain and fast as Roda. Develop and test on CRuby. For staging and production, [Spinel](https://github.com/matz/spinel) compiles the same source into one native executable with its own HTTP server.

- [docs/blueprint.md](docs/blueprint.md) describes where Road is going: principles, the ideas taken from Rails, Hanami and Roda, the `road` CLI contract, the Spinel rules and the milestones.
- [docs/server-poc.md](docs/server-poc.md) defines milestone M0: a Road + SQLite app load-tested on a 1-vCPU box.
- [BASELINE.md](BASELINE.md) is the measured compatibility matrix for the pinned compiler.

## What runs today

| Path | What it is |
| --- | --- |
| `lib/road.rb` | Road core: segment-tree router, typed `Request`/`Response`, form/HTML/JSON helpers, `Road.serve` for the native path and `Road.call(env)` for Rack on CRuby |
| `lib/road/server.rb` | `Road::Server`: plain-Ruby HTTP/1.1 event loop that Spinel compiles with no refusals into its single-threaded runtime, scaled by forked workers. Enforces header and body limits and an idle timeout, and exits cleanly on SIGTERM |
| `lib/road/transport.rb` | Socket transport for the server: epoll/kqueue and raw descriptors through FFI on native builds, `IO.select` and `TCPSocket` on CRuby |
| `lib/road/sqlite.rb` | `Road::SQLite`: typed statements over libsqlite3 through FFI on native builds, the sqlite3 gem on CRuby |
| `examples/board/` | The server PoC app ([docs/server-poc.md](docs/server-poc.md)): Road + SQLite, one source for CRuby and the native binary |
| `bin/board-load`, `bin/board-deploy` | Stepped k6 load with a verdict for each step, and the guarded staging deploy |
| `probes/road/probe.rb`, `probes/server/`, `examples/board/probe.rb` | Requests whose CRuby and native outputs must match byte for byte |
| `probes/native_http/` | Benchmark servers comparing Road, StaticRoda and an inline handler on `Road::Server` |
| `probes/frameworks/` | Which existing frameworks Spinel compiles, with reduced reproducers and a static Roda-compatible core |
| `probes/bench/` | In-process and wrk benchmarks against Roda, Cuba and MummyNG |
| `examples/hello/` | The first Sinatra-style example on the Roda fork (CRuby only) |

A Road app:

```ruby
class App < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end

  post "/echo" do |req, res|
    res.text req.body
  end
end
```

On CRuby, run it with any Rack server:

    bundle exec iodine -w 1 -t 1 -b 127.0.0.1 -p 4593 probes/road/config.ru

For the native build, the entry file hands the app to `Road::Server`:

```ruby
require_relative "app"
require_relative "lib/road/server"
Road::Server.from_env(App.handler).run   # BIND, PORT, WORKERS, IDLE_TIMEOUT
```

The board PoC is the worked example:

    $SPINEL_ROOT/bin/spinel --strict-require examples/board/bin/server.rb -o build/board/server
    BOARD_DB=build/board/board.sqlite3 PORT=8080 build/board/server
    curl -i http://127.0.0.1:8080/api/posts/1

## Requirements

- Ruby 4.0.10 and Bundler 4.1.0, which run the whole toolchain (no Python needed)
- a C toolchain and SQLite development headers
- Spinel, built from commit [`300660eb1ca64d84a3a1b954635ab5a5dfb5921f`](https://github.com/matz/spinel/tree/300660eb1) following its build instructions. Build the compiler and its runtime packages from that checkout, then set `SPINEL_ROOT` to its absolute directory. The default is a sibling checkout named `spinel`.
- optional: `wrk` and `k6` for load tests (`brew install wrk k6`)

## Verify

    bundle install
    SPINEL_ROOT=/path/to/spinel bin/probe > build/matrix.json
    SPINEL_ROOT=/path/to/spinel probes/frameworks/run static_roda static_roda_full

`bin/probe` checks the pinned compiler and then runs each fixture on CRuby. It compiles each fixture natively within a 30-second budget, runs the binary and compares the outputs. It also checks the Rack configs over real HTTP with `probes/http_host.rb`, and measures native startup and CPU. It also compiles the Road parity probes (`probes/road`, `probes/server`, `probes/sqlite_app.rb`, `examples/board/probe.rb`) and requires each native output to equal its CRuby output. It exits nonzero when a CRuby check fails, when any Road parity check fails, or when the native SQLite, startup or CPU check fails. Exploratory compiler failures and timeouts stay visible in the report. Raw logs and binaries live in `build/`.

To check one probe directly, for example Road's:

    ruby probes/road/probe.rb > build/road-ruby.txt
    $SPINEL_ROOT/bin/spinel --strict-require probes/road/probe.rb -o build/road-probe
    build/road-probe | diff build/road-ruby.txt -

## Working in this repository

See [AGENTS.md](AGENTS.md). Add a probe beside each feature, compare its CRuby output with the actual native executable, and record the compiler revision and any refusals.

Notes from each spike live in `notes/`. That folder is local and not committed. The committed conclusions are in `docs/` and `BASELINE.md`.
