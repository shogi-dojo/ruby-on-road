# Ruby on Road

Road is a Ruby web framework that agents drive from the command line. It aims to be as easy as Rails, and as plain and fast as Roda. Develop and test on CRuby. For staging and production, [Spinel](https://github.com/matz/spinel) compiles the same source into one native executable with its own HTTP server.

- [docs/blueprint.md](docs/blueprint.md) describes where Road is going: principles, the ideas taken from Rails, Hanami and Roda, the `road` CLI contract, the Spinel rules and the milestones.
- [docs/server-poc.md](docs/server-poc.md) defines milestone M0: a Road + SQLite app load-tested on a 1-vCPU box.
- [docs/road-api.md](docs/road-api.md) is the app API (routes, helpers, filters, handlers, cookies) and how it compares with Sinatra and Roda.
- [docs/benchmarks.md](docs/benchmarks.md) measures Road against Rails, Sinatra, Hanami and Roda.
- [docs/sequel-on-spinel.md](docs/sequel-on-spinel.md) explains why Road uses [Spinoff](https://github.com/shogi-dojo/spinoff) instead of Sequel.
- [docs/herb-on-spinel.md](docs/herb-on-spinel.md) tries the Herb ERB toolchain on Spinel.
- [docs/websockets-plan.md](docs/websockets-plan.md) plans WebSockets after MummyNG and Whisky.

## What runs today

| Path | What it is |
| --- | --- |
| `lib/road.rb` | Road core: segment-tree router, typed `Request`/`Response`, form/HTML/JSON helpers, `Road.serve` for the native path and `Road.call(env)` for Rack on CRuby |
| `lib/road/server.rb` | `Road::Server`: plain-Ruby HTTP/1.1 event loop that Spinel compiles with no refusals into its single-threaded runtime, scaled by forked workers. Enforces header and body limits and an idle timeout, and exits cleanly on SIGTERM |
| `lib/road/transport.rb` | Socket transport for the server: epoll/kqueue and raw descriptors through FFI on native builds, `IO.select` and `TCPSocket` on CRuby |
| `lib/road/version.rb`, `CHANGELOG.md` | `Road::VERSION` (semver) and the release notes |
| `lib/road/sqlite.rb` | `Road::SQLite`: typed statements over libsqlite3 through FFI on native builds, the sqlite3 gem on CRuby |
| `examples/board/` | The server PoC app ([docs/server-poc.md](docs/server-poc.md)): Road + SQLite, one source for CRuby and the native binary |
| `bin/board-load`, `bin/board-deploy`, `bin/board-vps`, `bin/board-mummy` | Stepped k6 load with a verdict for each step, the guarded staging deploy, the temporary load-test VPS and the MummyNG comparison run |
| `probes/`, `examples/board/probe.rb` | Requests whose CRuby and native outputs must match byte for byte |

A Road app:

```ruby
class App < Road
  get "/hello/:name" do |name|
    text "Hello, #{name}!"
  end

  post "/echo" do
    text body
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

    SPINEL_ROOT=... bin/road-build examples/board/bin/server.rb -o build/board/server
    BOARD_DB=build/board/board.sqlite3 build/board/server migrate
    BOARD_DB=build/board/board.sqlite3 PORT=8080 build/board/server
    curl -i http://127.0.0.1:8080/api/posts/1

## Versioning and releases

Road follows [Semantic Versioning](https://semver.org). `Road::VERSION` in
[lib/road/version.rb](lib/road/version.rb) is the current version, [CHANGELOG.md](CHANGELOG.md)
records each release, and each release is a `vX.Y.Z` tag. Before 1.0.0 a breaking change
bumps MINOR (0.2.0 -> 0.3.0) and anything else PATCH; from 1.0.0 breaking changes bump MAJOR.

- Every PR adds its lines under `## [Unreleased]`.
- To release, on a branch: `bin/release 0.3.0`. It moves Unreleased under `## [0.3.0] - date`,
  bumps `Road::VERSION`, updates the compare links and commits `chore: Release 0.3.0`.
- After that PR merges, on main: `bin/release --tag` tags `v0.3.0` and pushes the tag.
- `bin/probe` fails its `meta/version` check when `Road::VERSION` is not the newest release
  in CHANGELOG.md.
- Apps depend on a tag, never on main: `git submodule add` then `git -C vendor/road checkout v0.2.0`.
- Road itself pins `vendor/spinoff` to a Spinoff tag (`git -C vendor/spinoff checkout v0.2.0`, then commit
  the submodule), not to Spinoff's main; bumping it is a Changed line in the CHANGELOG.

## Requirements

- Ruby 4.0.10 and Bundler 4.1.0, which run the whole toolchain (no Python needed)
- a C toolchain and SQLite development headers
- Spinel, built from master commit [`b0c011c47541828faf858112f08b6c598ca5b2b8`](https://github.com/matz/spinel/tree/b0c011c47) following its build instructions. Build the compiler and its runtime packages from that checkout, then set `SPINEL_ROOT` to its absolute directory. The default is a sibling checkout named `spinel`.
- optional: `k6` for load tests (`brew install k6`)

## Verify

    git submodule update --init   # vendor/spinoff: Road::SQLite comes from Spinoff
    bundle install
    SPINEL_ROOT=/path/to/spinel bin/probe > build/matrix.json

`bin/probe` checks the pinned compiler, then runs each parity probe (`probes/road`, `probes/server`, `probes/road_sqlite.rb`, `examples/board/probe.rb`) on CRuby, compiles it natively within a 30-second budget, and requires the native output to equal the CRuby output byte for byte. It exits nonzero when any check fails. Raw logs and binaries live in `build/`.

`bin/probe --edge` is the canary: it moves a separate Spinel checkout (`SPINEL_EDGE_ROOT`, default `../spinel-edge`) to upstream `master`, rebuilds it, and runs the same probes into `build/edge/`. It is advisory. A failure there means master broke something Road relies on (reduce it and report upstream before the next Spinel release), and a new pass can mean a workaround is no longer needed. Road releases pin a Spinel release tag; pin a master commit only when Road needs an unreleased fix, and say why here. Road pins master `b0c011c47` because it fixes `case x when CONST` matching a same-named constant from another namespace, which Road::SQLite's column types rely on.

    git -C /path/to/spinel worktree add --detach ../spinel-edge   # once
    bin/probe --edge > build/edge/matrix.json

To check one probe directly, for example Road's:

    ruby probes/road/probe.rb > build/road-ruby.txt
    $SPINEL_ROOT/bin/spinel --strict-require probes/road/probe.rb -o build/road-probe
    build/road-probe | diff build/road-ruby.txt -

## Working in this repository

See [AGENTS.md](AGENTS.md). Add a probe beside each feature, compare its CRuby output with the actual native executable, and record the compiler revision and any refusals.

The earlier spikes (Roda, Sequel, Iodine and other frameworks under Spinel, the static Roda core, the first native HTTP servers and benchmarks, and the compatibility matrix) live in `notes/research/`, which is local and not committed. The conclusions that still matter are in `docs/`.
