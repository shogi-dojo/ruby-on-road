# Road vs snails (2026-12-09)

[snails](https://github.com/snails-rb/snails) at `64d2de7`: a Rails-shaped, API-only framework that Spinel compiles. Road at `8eb00fb` (this branch). Both run natively on the same M1 Max (10 cores). wrk runs on the same machine.

## Implementation

| | Road | snails |
|---|---|---|
| Scope | Router, typed Request/Response, server, SQLite over FFI. About 1.5k lines. | ActionController/ActionDispatch clones, Sqlx models, SQLite and PostgreSQL, jobs, mail, logging, tracing, CORS, cookies, migrations, a test harness, Docker/compose deploy. About 25k lines of runtime plus a shell CLI. |
| Process model | Forked workers, each with one kqueue/epoll event loop. Spinel's single-threaded runtime. | One process with a green thread per connection on Spinel's M:N threaded runtime. OS workers = main plus one per core (`SPINEL_WORKERS`). `-w N` preforks. |
| Router | Segment tree, built once. A match walks segments without splitting the path. | Scans the route table linearly. Each request runs `path.split("/")`, allocates a params Hash per candidate and a `MatchResult`. Supports globs, Regexp constraints and format extensions. |
| Request path | Parse into typed fields, call the block, write. | Parse, a request object, request id, remote-IP calculation, a params Hash, a controller instance with filters and rescue, a model object, then `render(json:)`. |
| SQLite | A prepared statement per worker, reset after each read. | A Sqlx model with a sharded connection pool of 8 (`DATABASE_POOL_SIZE`). FFI calls are marked `blocking: true`, so they run off the scheduler. |
| Allocator | System malloc | jemalloc, required at link time |
| Binary | 0.8 MB | 5.5 MB |
| Compiler | Spinel `300660eb1` | Spinel `6885b3227`, pinned in `pins.toml` and built from source here |

## Speed

The workload is snails-benchmark's scenario app: `GET /up` returns `{"status":"ok"}`, and `GET /items/:id` reads one row of a 10k-row SQLite table and returns 87 bytes of JSON. Both servers answer the same bytes, except that Road sends no `charset` or `Connection` header.

- snails runs in production mode with request logging off (`Snails.logger.level = :fatal`), as in the benchmark's `snails-no-logging` target.
- Road runs `probes/snails_compare/app.rb`.
- Each figure comes from an 8-second wrk run after a 2-second warm-up. CPU is the server processes' CPU time over the run (`probes/snails_compare/cpu_bench`).
- Each run was done twice, and the two agreed within 2%, except for one snails p99 outlier.

32 connections:

| Server | Route | req/s | Server CPU (cores) | req per CPU-second | p99 | RSS |
|---|---|---|---|---|---|---|
| Road, 1 worker | /up | 128,900 | 1.00 | **129,000** | 0.51 ms | 3 MB |
| snails, default | /up | 45,900 | 5.00 | 9,200 | 2.3 ms | 57 MB |
| snails, `SPINEL_WORKERS=2` | /up | 21,500 | 1.04 | 20,700 | 1.9 ms | 24 MB |
| Road, 1 worker | /items/:id | 81,200 | 1.00 | **81,500** | 0.77 ms | 4 MB |
| snails, default | /items/:id | 26,400 | 4.94 | 5,300 | 2.9 ms | 61 MB |
| snails, `SPINEL_WORKERS=2` | /items/:id | 17,400 | 1.75 | 9,900 | 6.2 ms | 27 MB |

Peak throughput, with wrk taking the remaining cores:

| Server | Route | req/s | Server CPU (cores) | p99 | RSS |
|---|---|---|---|---|---|
| Road, 4 workers, 32 connections | /up | 162,100 | 1.9 | 0.34 ms | 14 MB |
| Road, 4 workers, 256 connections | /up | 165,600 | 2.5 | 2.4 ms | 14 MB |
| snails, default, 256 connections | /up | 46,000 | 4.9 | 14 ms | 64 MB |
| Road, 4 workers, 32 connections | /items/:id | 155,100 | 3.1 | 0.38 ms | 18 MB |
| Road, 4 workers, 256 connections | /items/:id | 164,700 | 3.8 | 3.0 ms | 18 MB |
| snails, default, 256 connections | /items/:id | 36,400 | 6.3 | 40 ms | 95 MB |

Per CPU-second, Road does 6–14 times the work on `/up` and 8–15 times on `/items/:id`. Road's peak is 3.5–4.5 times snails', on fewer cores.

snails' published figures (50.9k req/s on `/up`, 6 cores, Linux) match what it does here. So the gap does not come from a broken local build.

## Where snails spends its time

I sampled snails serving `/items/:id` with `SPINEL_WORKERS=2`, using `sample` for 5 seconds. These are the top frames by self time:

1. `_tlv_get_addr`, the thread-local lookup of the M:N runtime. It is the largest single cost: 943 samples, against 350 for `sendto`.
2. Garbage collection and slab allocation: `sp_slab_free`, `sp_gc_mark`, the sweep, and `sp_gc_alloc*` together come to roughly 900 samples. That is the per-request objects: params, the controller, the model, strings.
3. Scheduler and thread overhead: `kevent`, `__psynch_mutexwait`, `add_thread`, `madvise`.
4. Dynamic dispatch and string work: `sp_poly_eq_slow`, `sp_str_hash_miss`, `sp_str_sub_range`, `sp_RemoteIp_s_calculate`, `Sqlx::Base.placeholder_count`.

The useful work (`sendto`, `recvfrom`, SQLite) is a small share. Road avoids most of these costs by design. It uses the single-threaded runtime, so it pays no TLS lookups or mutexes. Its typed fixed objects mean little garbage per request, and its router does no per-request splitting or Hash building.

## What this means for Road

- **Keep what makes Road fast.** That is the single-threaded event loop per forked worker and the typed request path. Avoid `Thread`/`Mutex` anywhere in the server path, because using them alone switches Spinel to the threaded runtime.
- **Adopt from snails.** snails has the parts an app needs that Road lacks: migrations and a schema dump, a test harness over real HTTP, structured logging with request ids, a toolchain pin with a source build, and deploy scaffolding. These are worth copying as tooling outside the request path.
- **Compare fairly.** Road's numbers here include no logging, no request id and no remote-IP handling. Adding a structured log line and a request id is the next fair comparison. Comparing at the same compiler revision is the other.

## Reproduce

```bash
# snails toolchain at its pin, built from matz/spinel (no prebuilt download):
git -C ../spinel-head worktree add --detach <dir> 6885b3227 && (cd <dir> && make deps && make -j && make install PREFIX=<prefix>)
# copy <prefix>/lib/spinel to $XDG_CACHE_HOME/snails/spinel/6885b3227/toolchain, then
# snails new; copy apps/scenario/snails/{app,db,config/routes.rb} from snails-benchmark;
# add `Snails.logger.level = :fatal` to config/environment.rb; bin/build-binary (needs `brew install jemalloc`)
$SPINEL_ROOT/bin/spinel --strict-require probes/snails_compare/server.rb -o build/snails-compare/road-items
probes/snails_compare/cpu_bench "road /items/42" 4602 /items/42 -- env DATABASE_PATH=items.sqlite3 PORT=4602 WORKERS=1 build/snails-compare/road-items
```
