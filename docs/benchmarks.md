# Benchmarks: Road against the CRuby frameworks

One scenario, six servers, one process each. The question is how much work each one
does per CPU-second, because that is what a small VPS sells.

## Scenario

- `GET /up` answers `{"status":"ok"}` as `application/json`.
- `GET /items/:id` reads one row of a 10,000-row SQLite table through a prepared
  statement and answers it as 87 bytes of JSON built with `JSON.generate`. A missing
  row answers 404.

Every app answers the same body bytes. The apps are in `probes/bench/`:

| Target | App | Server |
| --- | --- | --- |
| Rails 8.1.4.1 | `rails.ru`: one-file API app, production, logging off | Puma 8.1.3 |
| Sinatra 4.2.2 | `sinatra.ru`: `Sinatra::Base`, production, logging off | Puma 8.1.3 |
| Hanami | `hanami.ru`: hanami-router 3.0.1 + `Hanami::Action` (hanami-controller 2.3.3). A full Hanami app adds more middleware | Puma 8.1.3 |
| Roda 3.110.0 | `roda.ru`: no plugins | Puma 8.1.3 |
| Road on CRuby | `road.ru` → `road/app.rb` through `Road.call(env)` | Puma 8.1.3 |
| Road native | `road/server.rb`, the same `road/app.rb` compiled by Spinel `300660eb1` | `Road::Server`, 1 worker |

The CRuby apps share `items.rb` (the sqlite3 2.10.2 gem). Road uses `Road::SQLite`,
which wraps the same gem on CRuby and calls libsqlite3 through FFI natively. CRuby is
4.0.10 with YJIT. Puma runs in single mode with one thread (`-t 1:1 -w 0`), so every
target is one process on one core.

## Method

`probes/bench/run` starts each server, warms it up with 2 s of wrk, then runs wrk for
8 s (2 threads, 32 connections) and reads the server's CPU time from `ps` before and
after (`probes/bench/cpu_bench`). wrk runs on the same machine. Each target ran in two
passes; the table shows the better pass for each row. Apple M1 Max, macOS 15.8.1,
wrk 4.2.0, 2026-12-09.

```bash
SPINEL_ROOT=/path/to/spinel probes/bench/run            # all targets
SPINEL_ROOT=/path/to/spinel probes/bench/run roda road-native
```

## Results (Mac)

`GET /up`:

| Target | req/s | CPU (cores) | req per CPU-second | vs Rails | p99 | RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Rails | 7,900 | 1.05 | 7,500 | 1.0× | 5.6 ms | 92 MB |
| Sinatra | 15,800 | 1.08 | 14,600 | 1.9× | 3.6 ms | 65 MB |
| Hanami | 22,500 | 1.05 | 21,400 | 2.9× | 2.3 ms | 59 MB |
| Roda | 31,300 | 1.05 | 29,900 | 4.0× | 2.1 ms | 54 MB |
| Road on CRuby | 32,200 | 1.07 | 30,100 | 4.0× | 1.8 ms | 54 MB |
| **Road native** | **138,000** | 0.99 | **138,700** | **18.5×** | 0.50 ms | 4 MB |

`GET /items/:id`:

| Target | req/s | CPU (cores) | req per CPU-second | vs Rails | p99 | RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Rails | 7,300 | 1.05 | 7,000 | 1.0× | 6.0 ms | 94 MB |
| Sinatra | 13,800 | 1.08 | 12,900 | 1.8× | 3.8 ms | 65 MB |
| Hanami | 19,000 | 1.05 | 18,200 | 2.6× | 2.7 ms | 60 MB |
| Roda | 26,300 | 1.05 | 24,900 | 3.6× | 2.1 ms | 55 MB |
| Road on CRuby | 27,800 | 1.06 | 26,200 | 3.7× | 1.9 ms | 52 MB |
| **Road native** | **82,200** | 0.99 | **82,800** | **11.8×** | 0.77 ms | 5 MB |

What this says:

- On CRuby, Road is as fast as Roda, the fastest of the established frameworks, and
  about 2× Sinatra and 4× Rails per CPU-second.
- Compiled, the same source does 4.6× Roda on `/up` and 3.3× on `/items/:id`, at a
  tenth of the memory. On `/items/:id` SQLite and JSON are a larger share of the work,
  so the gap narrows.
- The wrk client shares the machine, so absolute req/s is capped by it; the
  per-CPU-second column is the comparable one.

## Before and after the new app API

The Sinatra-look API ([road-api.md](road-api.md)) changed how route blocks are called
and added filters, handlers, halt, cookies and merged params. Same machine, same
passes, Road built from `main` (the old `|req, res, id|` API) against this branch:

| Route | Road native, main | Road native, new API | Road CRuby, main | Road CRuby, new API |
| --- | ---: | ---: | ---: | ---: |
| `/up` | 128,000 | 138,700 | 29,800 | 30,100 |
| `/items/:id` | 82,000 | 82,800 | 26,300 | 26,200 |

The differences are within run-to-run noise (separate runs of `main` alone ranged from
124k to 135k on `/up`). The new API costs nothing measurable on the hot path.

## Results (VPS)

Pending: the same run on a 1-vCPU Vultr box, with wrk on a separate machine.
