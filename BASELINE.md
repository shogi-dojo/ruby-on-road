# First compatibility baseline

Measured on macOS 15.8.1 arm64 with CRuby 4.0.10, Bundler 4.1.0 and Spinel at `719eae492d8d52dd29a8b9767ffb9405f66a9784`. The application uses Roda 3.110.0, Rack 3.2.9 and Sequel 5.110.0. CRuby uses sqlite3 2.10.2. The Spinel checkout supplies its own sqlite3 2.9.5 package.

| Path | CRuby | Spinel | Observation |
| --- | --- | --- | --- |
| Roda GET / without database boot | Pass | Compile timeout | The checked-in probe reached 30 seconds. A separate longer minimal Roda compilation rejected nonliteral arguments to def_delegators in rack/lint.rb:945. |
| Direct SQLite select | Pass | Pass | Both executables returned 42. The native compiler deferred five refusals on other paths. |
| Sequel load, SQLite adapter selection, dataset query | Three passes | Three compile failures | Strict require resolution stops at sequel_pg/model, a guarded optional PostgreSQL optimization in Sequel. Adapter selection and dataset execution remain unverified on Spinel. |
| Roda GET /answer with seeded SQLite row | Pass | Compile failure | The combined boot hits the same Sequel require. |
| Iodine 0.8.7 load | Pass | Compile failure | Spinel cannot resolve iodine/iodine, the native extension. |
| Iodine config.ru | Pass | Blocked at Iodine load | HTTP 200 with the database value, HTTP 404, body echo, text/plain and clean shutdown. |
| Iodine config.nru | Pass | Blocked at Iodine load | Same HTTP checks plus first and second fragments from a direct on_http handler. |
| Upstream WEBrick 1.9.2 native server control | Native control only | Runtime failure | Compiled with upstream's deferred-refusal flags. On startup, httpstatus.rb:127 executed an unsupported const_set. |

## Native performance

Each sample measures process launch through exit on the same machine. Startup uses a binary that prints ok. The CPU fixture starts four threads with independent seeds and runs eight million modular updates in each. The main thread joins them and checks their summed result. With SPINEL_WORKERS=5, the runtime can schedule four helper workers beside main. Each timing below is the median of seven runs and includes process startup.

| Fixture | SPINEL_WORKERS | Median wall time | Verified output |
| --- | ---: | ---: | ---: |
| startup | 1 | 3.595 ms | ok |
| cpu | 1 | 164.627 ms | 2487672 |
| cpu | 5 | 44.926 ms | 2487672 |

Run `bin/probe` to obtain all samples and diagnostics on another machine. These measurements cover the two fixture executables. Application startup and HTTP throughput require a working native web stack.
