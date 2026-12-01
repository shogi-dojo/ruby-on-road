# Compatibility baselines

## Spinel head 300660eb1 (current pin)

On 2026-12-01 `bin/probe` was repinned to Spinel `300660eb1ca64d84a3a1b954635ab5a5dfb5921f` (`spinel 2026.11.29+184`). Road, the native HTTP server and StaticRoda were all verified on that revision. The run used the same machine, CRuby, gems and 30-second compile budget as the first baseline below. Every CRuby check passes, and `bin/probe` exits 0.

| Path | 719eae49 | 300660eb1 | Observation on head |
| --- | --- | --- | --- |
| Roda GET / without database boot | Compile failure | Timeout (30 s) | Head gets further into the Roda fork and runs out of budget. The framework spike measured an 87 s compile with 19 refusals. The budget stays at 30 s, and Road replaces Roda on the native path |
| Direct SQLite select | Pass | Pass, 4.0 s compile | Both runtimes print 42 |
| Sequel load, adapter selection, dataset query, integrated GET /answer | Compile failure | Compiler crash | Prism asserts in `pm_constant_pool_id_to_constant` 0.02 s into compiling Sequel, before any refusal is reported. This is a Spinel bug and still needs a reduced reproducer |
| Iodine 0.8.7 load | Compile failure | Compile failure | `iodine/iodine` is a C extension |
| Hello example on the Roda fork | Compile failure | Timeout (30 s) | Same as Roda above |
| Upstream WEBrick native server control | Runtime failure | Timeout (30 s) | Compiled with `--defer-refusals` |
| startup | 3.595 ms | 3.651 ms | SPINEL_WORKERS=1, median of seven |
| cpu, SPINEL_WORKERS=1 / 5 | 164.6 / 44.9 ms | 159.2 / 44.9 ms | Output 2487672 on both runtimes |

The native web path is now Road on its own server (`probes/road`, `probes/native_http`). It has no Rack, Roda, Sequel or Iodine. The Roda/Sequel/Iodine rows stay in the matrix as a record of the original stack.

## First baseline (719eae49)

Measured on macOS 15.8.1 arm64 with CRuby 4.0.10, Bundler 4.1.0 and Spinel at `719eae492d8d52dd29a8b9767ffb9405f66a9784`. The application uses Roda 3.110.0 from the [shogi-dojo/roda](https://github.com/shogi-dojo/roda/tree/spinel-compat) fork at `a1bcaf4c`, Rack 3.2.9 and Sequel 5.110.0. CRuby uses sqlite3 2.10.2. The Spinel checkout supplies its own sqlite3 2.9.5 package.

| Path | CRuby | Spinel | Observation |
| --- | --- | --- | --- |
| Roda GET / without database boot | Pass | Compile failure after 10 s | Upstream Roda reached the 30-second budget. A separate longer minimal Roda compilation rejected nonliteral arguments to def_delegators in rack/lint.rb:945. With the fork, Rack's lint is no longer loaded, and compilation stops at the same Roda core refusals as the hello example. |
| Direct SQLite select | Pass | Pass | Both executables returned 42. The native compiler deferred five refusals on other paths. |
| Sequel load, SQLite adapter selection, dataset query | Three passes | Three compile failures | Strict require resolution stops at sequel_pg/model, a guarded optional PostgreSQL optimization in Sequel. Adapter selection and dataset execution remain unverified on Spinel. |
| Roda GET /answer with seeded SQLite row | Pass | Compile failure | The combined boot hits the same Sequel require. |
| Iodine 0.8.7 load | Pass | Compile failure | Spinel cannot resolve iodine/iodine, the native extension. |
| Iodine config.ru | Pass | Blocked at Iodine load | HTTP 200 with the database value, HTTP 404, body echo, text/plain and clean shutdown. |
| Iodine config.nru | Pass | Blocked at Iodine load | Same HTTP checks plus first and second fragments from a direct on_http handler. |
| Hello example, direct requests and Iodine HTTP | Pass | Compile failure after 11 s | Upstream Roda timed out after 30 s, and a 180-second attempt also produced no diagnostic. Spinel resolves every literal require statically, including Roda's `require "rack"` fallback in a rescue branch. Compiling `require "rack"` alone fails at rack/builder.rb:6 on `binding`. Roda also calls `const_set` in roda/response.rb. The fork requires only rack/version and rack/request and spells out the header constants. With the fork, Spinel stops with 13 refusals in Roda's core: `Class.new(parent)` for per-app request and response subclasses, string `class_eval`, `instance_method` arity checks, class methods added by `extend`, and `attr_reader` on a computed module. With `--defer-refusals`, the generated C calls an undeclared `sp_RequestMethods_match_method` (Spinel code generation). |
| Upstream WEBrick 1.9.2 native server control | Native control only | Runtime failure | Compiled with upstream's deferred-refusal flags. On startup, httpstatus.rb:127 executed an unsupported const_set. |

## Native performance

Each sample measures process launch through exit on the same machine. Startup uses a binary that prints ok. The CPU fixture starts four threads with independent seeds and runs eight million modular updates in each. The main thread joins them and checks their summed result. With SPINEL_WORKERS=5, the runtime can schedule four helper workers beside main. Each timing below is the median of seven runs and includes process startup.

| Fixture | SPINEL_WORKERS | Median wall time | Verified output |
| --- | ---: | ---: | ---: |
| startup | 1 | 3.595 ms | ok |
| cpu | 1 | 164.627 ms | 2487672 |
| cpu | 5 | 44.926 ms | 2487672 |

Run `bin/probe` to obtain all samples and diagnostics on another machine. These measurements cover the two fixture executables. Application startup and HTTP throughput require a working native web stack.
