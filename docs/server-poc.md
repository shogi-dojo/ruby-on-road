# Server PoC: how many users can one small box serve?

Milestone M0 of the [blueprint](blueprint.md). The video "How Many Users Can a $12 Server Handle?" used 1 shared vCPU and 2 GB of RAM, with nginx, Node.js and Postgres on one box. It ramped k6 virtual users until the error and latency thresholds broke, then made two caching changes. This PoC repeats that test for the smallest real Road app, with the app and its database on one box. It measures performance and functionality together.

## Questions

1. How many realistic users can a native Road binary with SQLite serve on 1 vCPU before p95 latency or errors cross the thresholds?
2. How does the same source compare on CRuby + YJIT behind Iodine, on the same box?
3. What is the raw throughput per endpoint, and what limits it first: CPU, CPU steal, SQLite writes or memory?
4. Does every functional check pass on both runtimes, before and after the load?

## The app: `examples/board`

A message board. Its shape is the one the blueprint prescribes, so the PoC also tests the layout.

| Route | Response | Exercises |
| --- | --- | --- |
| `GET /health` | `ok`, text/plain | Server and router floor |
| `GET /` | HTML list of the 20 latest posts | SQLite read, HTML escaping, string building |
| `GET /posts/:id` | HTML page of one post, 404 if missing | Path param, indexed read |
| `GET /api/posts/:id` | JSON object, 404 if missing | JSON encoding |
| `POST /posts` | Form create, then 303 to `/posts/:id`. 422 when the title or body is empty | Form decoding, SQLite write in WAL mode |

Each worker process opens its own connection to one SQLite file in WAL mode. `WORKERS` sets the number of forked processes. The first run seeds 10,000 posts.

The native entry is `examples/board/bin/server.rb`. It runs on `Road::Server`, `lib/road/server.rb`. The CRuby entry is `examples/board/config.ru` (`run Board`) on Iodine with YJIT.

## Functional checks

`examples/board/probe.rb` sends a fixed list of requests through `Board.serve` and prints each status, its headers and the body. The CRuby output and the native output must be identical. The probe covers:

- every route above
- 404 on a missing post, 405 on a wrong method, 422 on an empty form
- HTML escaping of `<script>` in a title
- percent-decoding of form fields

The server hardening probe covers the transport: 431 for a head over 8 KiB, 413 for a body over 64 KiB, an idle socket closed after the timeout, pipelined requests, and a clean exit on SIGTERM.

## Load

k6 is installed with `brew install k6`. The scripts are in `examples/board/load/` and are run by `bin/board-load`.

**`users` scenario** (ramping virtual users, like the video). Each VU loops:

1. `GET /`, think 1–3 s
2. `GET /posts/:id` for a random seeded id, think 1–3 s
3. `GET /api/posts/:id`, think 1–2 s
4. One loop in ten: `POST /posts`, then follow the redirect

Stages climb 100 → 500 → 1,000 → 2,000 → 4,000 VUs. Each stage has a 30 s climb and a 60 s hold.

**`raw` scenario** (constant arrival rate, no think time). It runs separately against `/health`, `/api/posts/:id` and `/`, stepping the rate until a threshold breaks. Its result is requests per second, which can be compared with the earlier wrk numbers.

### A step passes when

During its hold (from 15 s after the climb until 10 s before the end), all of these hold. They are the same criteria as the dojo-platform game-server load tests, so the results compare across projects.

- latency p95 under 500 ms
- errors (`http_req_failed`) under 1%
- host CPU p95 at most 80%
- at least 80 MiB of RAM available
- no OOM kill

A run stops early when p95 goes over 3 s. The result of a run is the highest step that passes.

## Environments

| Target | Box | Notes |
| --- | --- | --- |
| `local` | Apple M1 Max, loopback | Smoke and regression only. k6 and the server compete for cores |
| `vps` (primary) | `road-board-poc`: Vultr `vhp-1c-2gb-amd` (1 AMD EPYC Genoa vCPU, 2 GB, $12/month) in Warsaw, Debian 13 | Isolated "$12 server" created by `bin/board-vps`. Kept running until v1.0 performance is settled. k6 runs on a temporary `road-board-loadgen` (`vhp-4c-8gb-amd`, same region, about 0.35 ms away), created for each campaign and deleted after it |
| `staging` | dojo-platform staging VPS (`vultr`): 1 vCPU, about 960 MiB, Linux x86_64 | Shared with the staging shogi, igo and japan-dojo-games services. Not used while the isolated box exists |

Staging safety:

- **Deploy guard.** `bin/board-deploy` reads a gitignored `.env.board-staging` (`SSH_HOST`, `SSH_USER`, `GUARD`, `REFUSE_HOST`). It runs `GUARD` on the host before touching anything, and refuses when `SSH_HOST` equals `REFUSE_HOST`.
- **Service limits.** The unit runs with `MemoryMax=256M`, so the board cannot starve its neighbours.
- **Target check.** `bin/board-load` refuses targets other than loopback and the staging name.
- **Coordination.** Each staging run is agreed beforehand: the time window, and how k6 reaches the app (an nginx vhost behind Cloudflare, or a temporary port). `bin/board-undeploy` removes the unit afterwards.

## How to run

Locally:

    SPINEL_ROOT=... bin/road-build examples/board/bin/server.rb -o build/board/server
    BOARD_DB=build/board/local.sqlite3 build/board/server migrate
    BOARD_DB=build/board/local.sqlite3 PORT=8080 build/board/server &
    bin/board-load --label native                                          # users scenario
    bin/board-load --scenario raw --endpoint /api/posts/:id --levels 10000,20000,40000 --label native

The CRuby run uses the same source on Iodine. Iodine changes the working directory, so pass `BOARD_DB` as an absolute path:

    BOARD_DB=$PWD/build/board/local.sqlite3 RUBYOPT=--yjit bundle exec iodine -w 1 -t 1 -b 127.0.0.1 -p 8080 examples/board/config.ru

On the isolated VPS (needs `vultr-cli` configured and the account's SSH key):

    bin/board-vps up                                  # create road-board-poc (or reuse it), write .env.board-vps
    BOARD_ENV=.env.board-vps bin/board-deploy --install-deps --bind 0.0.0.0 --allow-from "$(curl -s https://api.ipify.org)"
    bin/board-vps loadgen-up                          # k6 machine next to it; opens the port for it only
    BOARD_ENV=.env.board-vps bin/board-load --target staging --scenario raw --endpoint /api/posts/:id \
      --levels 5000,10000,15000,20000,30000 --climb 15 --hold 40 --max-vus 3000 --label native-api
    BOARD_ENV=.env.board-vps bin/board-load --target staging --levels 500,1000,2000,4000,6000,8000 --label native-users
    bin/board-vps loadgen-down                        # after every campaign
    bin/board-vps snapshot                            # optional: image of the deployed box
    bin/board-vps up --snapshot ID                    # later: restore the box from that image
    bin/board-vps down                                # when the box is no longer needed

`.env.board-vps` refuses every other instance in the account (staging and production included), and `GUARD` checks the hostname before any change. Vultr's firewall group admits SSH and port 18080 only from this machine and the load generator. Debian's `ufw` gets the same narrow openings. The Spinel build needs Debian's `ruby` for its generators, and `--install-deps` installs it.

On staging, first write `.env.board-staging` (gitignored; the fields are described in `tools/staging.rb`), then:

    bin/board-deploy --dry-run           # print every command, change nothing
    bin/board-deploy                     # guard, build Spinel + board on the host, start road-board.service
    bin/board-load --target staging --label native
    bin/board-undeploy                   # stop and remove the unit (--purge also deletes /opt/road)

`bin/board-deploy` stops with a list of missing packages instead of installing them. `--install-deps` runs `apt-get install` on the host, which counts as a system change on a shared box: agree on it first. The unit binds `127.0.0.1:18080` by default. Before load runs, decide how k6 reaches it: an nginx vhost on the edge, or `--bind 0.0.0.0` behind a temporary firewall rule. Set `BOARD_URL` to match.

## What to record

For each run, keep `build/board/<target>-<runtime>-<date>/`, containing:

- the k6 summary JSON
- the per-step verdict
- `vmstat 1` from the host (CPU, steal, free memory)
- the server's RSS
- the compiler revision
- the binary size

Add one row per run to the table below.

| Date | Target | Runtime | Workers | Highest passing step (VUs) | req/s at that step | p50 / p95 / p99 | Host CPU p95 | Steal | RSS | First limit hit |
| --- | --- | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: | --- |
| 2026-12-01 | vps | native, `IO.select` loop | 1 | 2,000 | 1,162 | 0.7 / 1.1 / 1.6 ms | 58% | 0% | 6–8 MB | CPU (94% at 4,000 VUs, p95 1.8 ms) |
| 2026-12-01 | vps | native, epoll | 1 | 8,000 (12,000 in one stepped run) | 4,653 | 0.4 / 2.4 / 5.2 ms | 45% | 0% | 242 MB peak | Memory: the unit's 256 MB cap at 12,000 connections (p95 2.5–4.4 s) |
| 2026-12-01 | vps | native, epoll + raw descriptors | 1 | 16,000 | 9,275 | 0.5 / 35.7 / 104 ms | 77% | 0% | 82 MB peak | CPU (97% at 20,000 VUs, p95 256 ms, 0 errors) |

Raw throughput:

| Date | Target | Runtime | Endpoint | Highest passing rate (req/s) | p95 |
| --- | --- | --- | --- | ---: | ---: |
| 2026-12-01 | vps | native, `IO.select` loop | `/health` | 10,000 (37.7k delivered at the 40k step, p95 1.1 ms, failing only on CPU) | 0.3 ms |
| 2026-12-01 | vps | native, epoll + raw descriptors | `/health` | 40,000 (65% CPU) | 1.0 ms |
| 2026-12-01 | vps | MummyNG 0.7.0-dojo.1, 1 worker | `/hello/Ada` | 30,000 (33k delivered at the 40k step, p95 21.5 ms) | 4.7 ms |
| 2026-12-01 | vps | native, `IO.select` loop | `/api/posts/:id` | 10,000 (27.8k delivered at the 30k step) | 0.3 ms |
| 2026-12-01 | vps | native, epoll + raw descriptors | `/api/posts/:id` | 20,000 (27.4k delivered at the 30k step) | 1.0 ms |
| 2026-12-01 | vps | native, `IO.select` loop | `/` | 6,000 | 0.5 ms |
| 2026-12-01 | vps | native, epoll + raw descriptors | `/` | 8,000 (12k delivered at 88% CPU, p95 1.0 ms) | 0.5 ms |
| 2026-12-01 | local | native, 1 worker | `/api/posts/:id` | 40,000 (49k delivered at the 60k step) | 3.8 ms |
| 2026-12-01 | local | CRuby 4.0.10 + YJIT, Iodine `-w 1 -t 1` | `/api/posts/:id` | 20,000 (40k delivered at the 60k step) | 0.4 ms |
| 2026-12-01 | local | native, 1 worker | `/` | 20,000 in the first run, 10,000 in a rerun (17–22k delivered) | 3.5 ms |
| 2026-12-01 | local | CRuby 4.0.10 + YJIT, Iodine `-w 1 -t 1` | `/` | 10,000 (17k delivered) | 0.5 ms |

## Local findings (2026-12-01)

Setup: Apple M1 Max, Spinel `300660eb1`, 10,000 seeded posts, and k6 2.3 with up to 2,000 VUs on the same machine. Each raw step climbs for 10 s and holds for 30 s. Local results only rank the runtimes, because k6 competes for the same cores. The staging run is the real test.

- **Per CPU-second (wrk, 64 connections)**, single-threaded native versus CRuby + YJIT on Iodine, which uses about 1.5 cores for one worker:

  | Endpoint | Native | CRuby + YJIT |
  | --- | ---: | ---: |
  | `/health` | 122k | 59k |
  | `/api/posts/:id` | 70k | 39k |
  | `/` | 25k | 15k |

  RSS is 6–8 MB native against about 74 MB on CRuby.
- **Accepting one connection per wake starved new connections under load.** With 2,000 connections, native `/api` stalled at 22k req/s with connect timeouts. `Road::Server` now drains up to 256 pending accepts per wake and asks for a 1,024 backlog. After that change it delivers 40k (passing) to 49k with no errors.
- **SQLite pulled in the threaded runtime.** The sqlite3 package creates a `Mutex` for fork tracking, and any `Mutex` links Spinel's threaded runtime. That costs 3% on `/health`, 13% on `/api` and 25% on `/`. The board first shadowed it in native builds. It now uses `Road::SQLite` (`lib/road/sqlite.rb`), which calls libsqlite3 through FFI and never loads the package.
- **`IO.select` is `poll()` in Spinel**, rebuilt on every call, so each pass costs O(open connections). This did not limit the 2,000-connection local runs. On the VPS it did, and the server now polls with epoll/kqueue (see the VPS findings).

## VPS findings (2026-12-01)

Setup: `road-board-poc` (Vultr `vhp-1c-2gb-amd`, 1 AMD EPYC Genoa vCPU, 2 GB, Debian 13, Warsaw), Spinel `300660eb1` built with gcc 14 on the box, `WORKERS=1`, `MemoryMax=256M`, 10,000 seeded posts. k6 2.3 ran on `road-board-loadgen` (4 vCPU, same region, 0.35 ms away). Raw steps climb 15 s and hold 40 s; users steps climb 30–60 s and hold 60 s. The host is judged over SSH: CPU and steal from `/proc/stat`, MemAvailable, and kernel OOM lines. No run had a single failed request, and CPU steal stayed at 0–1%. Every step that failed, failed on the 80% host-CPU rule or the memory cap, never on latency or errors, until the box was saturated.

Three changes, each measured on the box:

1. **`IO.select` was the bottleneck.** `perf` at 20k req/s on `/health` put about 27% of all CPU in the kernel's `poll()` path (`tcp_poll`, `sock_poll`, `fdget`, wait-queue add and remove) and about 2% in Road. Spinel's `IO.select` is `poll()` over every open socket on every wake. `lib/road/transport.rb` now polls with epoll on Linux and kqueue on macOS through Spinel FFI (`ffi_source` + `ffi_func`), and CRuby keeps `IO.select`. Host CPU at 20k req/s on `/health` fell from 93% to 56%, and the users scenario went from 2,000 to 8,000–12,000 VUs.
2. **Spinel's IO objects cost about 20 KB per connection.** Each socket kept a 16 KB read buffer (`SP_IO_RBUF_MIN`) and a stdio `FILE`. At 12,000 keep-alive connections the worker reached 242 MB and the unit hit its 256 MB cap 47,000 times; the reclaim stalls pushed p95 to 2.5–4.4 s with the CPU at 70%. The native transport now accepts, reads and sends on raw nonblocking descriptors (`accept4`, `read`, `send` with `MSG_NOSIGNAL`), returning bytes through `:binstr`. 8,000 open connections now take 7 MB locally (3.7 MB idle), and the worker peaked at 82 MB at 20,000 VUs. The users scenario passes at 16,000 VUs.
3. **The sqlite3 package's emulated C API.** A local profile of `/` showed about 13% in `sp_cext_sweep_handles`, `sp_cext_mark_roots` and friends: every value that crosses the package's C API is a handle that each garbage collection walks. `Road::SQLite` (`lib/road/sqlite.rb`) calls libsqlite3 directly through FFI with typed `bind_int`/`bind_text`/`step`/`int`/`text`, and wraps the sqlite3 gem on CRuby. Locally (wrk, 64 connections, interleaved A/B on a loaded machine) `/` went from 23–26k to 33–43k req/s and `/api` from 63–69k to 58–78k. The board now compiles with no refusals, into an 857 KB binary instead of 1.8 MB, and needs no `fork_safety` shadow. Not yet measured on the box.

**Against MummyNG on the same box.** `bin/board-mummy` builds the MummyNG hello (`examples/board/load/mummy_hello.nim`, Nim 2.4.2, `--mm:orc --threads:on -d:release`, one worker thread) and runs it in place of the board on the same port. MummyNG passes 30,000 req/s and delivers 33k at the 40k step, with p95 at 21.5 ms and the CPU at 84%: its event-loop thread hands every request to a worker thread, which costs a context switch on one vCPU. Road on epoll passes 40,000 req/s at 65–74% CPU with p95 at 1.0–1.3 ms, and delivers 37k at the 50k step, where the load generator rather than the server ran short. At 20,000 req/s Road uses 51–56% CPU against MummyNG's 71–75%. With the default 1,024-descriptor limit MummyNG exits ("Maximum number of descriptors is exhausted"), so it runs with `LimitNOFILE=65536`, the board's own limit.

**Still open.** The board's cgroup (process plus kernel socket buffers and page cache) peaked at 272 MiB at 20,000 VUs and met its 256 MB cap 23,000 times, although the process itself peaked at 82 MB. `/` and `/api` are now limited by CPU in rendering and SQLite. The CRuby comparison on the box and `WORKERS=2` have not run yet.

## VPS findings (2026-12-08)

Same box and load generator as above, Road at `8eb00fb` (Spinel `300660eb1`), `WORKERS=1`.

**Users scenario (k6, climb 60 s, hold 60 s, steps 8k, 12k, 16k, 20k).** Every step passes, with no failed requests, no TCP listen drops, no OOM kills, a 57 MB worker and a WAL that stays near 4 MB:

| Users | req/s | p95 | Server CPU avg / p95 | k6 host CPU avg / p95 |
| --- | ---: | ---: | ---: | ---: |
| 8,000 | 4,656 | 0.7 ms | 29% / 34% | 26% / 30% |
| 12,000 | 6,980 | 1.8 ms | 40% / 46% | 40% / 71% |
| 16,000 | 9,237 | 64 ms | 54% / 60% | 50% / 72% |
| 20,000 | 10,869 | 453 ms | 61% / 70% | 63% / 96% |

At 20,000 users the 4-vCPU k6 host, not the server, sets the latency. The Dec 2 run of the same sequence failed at 16,000 users (p95 860–980 ms at 60% CPU). That did not reproduce in two runs, so its cause is unknown. Moving WAL checkpoints into a background process made no difference at 12,000 or 16,000 users.

**Ceiling (wrk 4.1 from the same 4-vCPU host, 30 s per step).** The users scenario's request mix with no think time: `/`, `/posts/:id` and `/api/posts/:id` about a third each, plus 3% `POST /posts`. wrk is a C client, so it used about 20% of the load generator while the server's CPU sat at 99–100%:

| Open connections | req/s | p50 | p99 | Timeouts |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 24,355 | 40 ms | 59 ms | 0 |
| 5,000 | 23,357 | 211 ms | 289 ms | 0 |
| 10,000 | 22,500 | 433 ms | 1.04 s | 0 |
| 20,000 | 21,543 | 711 ms | 2.59 s | 2,366 (0.36%) |

So one vCPU serves about 22,000–24,000 mixed requests a second. Throughput drops only about 12% from 1,000 to 20,000 open connections. Latency in a closed-loop run is connections divided by throughput, so these rows give the capacity, and the k6 table gives the latency that real users see. The script is `examples/board/load/wrk-mix.lua` (`wrk -t4 -c1000 -d30s --latency -s wrk-mix.lua http://BOX:18080`).

Both boxes were deleted after this run, without a new snapshot. To run again, use `bin/board-vps up`, `bin/board-deploy --install-deps --bind 0.0.0.0` and `bin/board-vps loadgen-up`.

## Optimizations to try after the first run

Make one change at a time, rerun the same scenario, and record the delta:

1. Cache the rendered `/` for one second, invalidated by `POST /posts`. This is the video's first change.
2. SQLite pragmas: `cache_size`, `mmap_size`. Locally, `locking_mode=EXCLUSIVE` and `mmap_size` made no measurable difference to `/` or `/api`. `synchronous=NORMAL` and prepared statements per worker are already in place.
3. Use `WORKERS=2` on 1 vCPU, which overlaps fsync with request work.
4. Enable keep-alive and compression at the nginx edge.

## Out of scope for M0

- TLS in the binary (the edge proxy terminates it)
- HTTP/2
- sessions and authentication
- assets
- multiple hosts
