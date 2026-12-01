# Ruby on Road

Road is a Ruby web framework that agents drive from the command line. It aims to be as easy as Rails, and as plain and fast as Roda. Develop and test on CRuby. For staging and production, [Spinel](https://github.com/matz/spinel) compiles the same source into one native executable with its own HTTP server.

- [docs/blueprint.md](docs/blueprint.md) describes where Road is going: principles, the ideas taken from Rails, Hanami and Roda, the `road` CLI contract, the Spinel rules and the milestones.
- [docs/server-poc.md](docs/server-poc.md) defines milestone M0: a Road + SQLite app load-tested on a 1-vCPU box.
- [BASELINE.md](BASELINE.md) is the measured compatibility matrix for the pinned compiler.

## What runs today

| Path | What it is |
| --- | --- |
| `probes/road/lib/road.rb` | Road core: segment-tree router, typed `Request`/`Response`, `Road.serve` for the native path and `Road.call(env)` for Rack on CRuby |
| `probes/native_http/` | Plain-Ruby HTTP/1.1 server that Spinel compiles with no refusals. `server_event.rb` is the single-threaded event loop, scaled by forked workers |
| `probes/road/probe.rb` | 32 requests whose CRuby and native outputs must match byte for byte |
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

For the native build, compile and start the event-loop server:

    $SPINEL_ROOT/bin/spinel --strict-require probes/native_http/server_event.rb -o build/native_http/server_event
    APP=road PORT=4592 build/native_http/server_event
    curl -i http://127.0.0.1:4592/hello/Ada

## Requirements

- Ruby 4.0.10 and Bundler 4.1.0, which run the whole toolchain (no Python needed)
- a C toolchain and SQLite development headers
- Spinel, built from commit [`300660eb1ca64d84a3a1b954635ab5a5dfb5921f`](https://github.com/matz/spinel/tree/300660eb1) following its build instructions. Build the compiler and its runtime packages from that checkout, then set `SPINEL_ROOT` to its absolute directory. The default is a sibling checkout named `spinel`.
- optional: `wrk` and `k6` for load tests (`brew install wrk k6`)

## Verify

    bundle install
    SPINEL_ROOT=/path/to/spinel bin/probe > build/matrix.json
    SPINEL_ROOT=/path/to/spinel probes/frameworks/run static_roda static_roda_full

`bin/probe` checks the pinned compiler and then runs each fixture on CRuby. It compiles each fixture natively within a 30-second budget, runs the binary and compares the outputs. It also checks the Rack configs over real HTTP with `probes/http_host.rb`, and measures native startup and CPU. It exits nonzero when a CRuby check fails, or when the native SQLite, startup or CPU check fails. Exploratory compiler failures and timeouts stay visible in the report. Raw logs and binaries live in `build/`.

To check Road parity directly:

    ruby probes/road/probe.rb > build/road-ruby.txt
    $SPINEL_ROOT/bin/spinel --strict-require probes/road/probe.rb -o build/road-probe
    build/road-probe | diff build/road-ruby.txt -

## Working in this repository

See [AGENTS.md](AGENTS.md). Add a probe beside each feature, compare its CRuby output with the actual native executable, and record the compiler revision and any refusals.

Notes from each spike live in `notes/`. That folder is local and not committed. The committed conclusions are in `docs/` and `BASELINE.md`.
