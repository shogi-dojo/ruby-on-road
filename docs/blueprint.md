# Road blueprint

Road is a Ruby web framework that agents can drive from the command line. It aims to be as easy as Rails, and as plain and fast as Roda. The same application source runs on CRuby in development and test. [Spinel](https://github.com/matz/spinel) compiles it to one native executable for staging and production.

This document describes where Road is going. The README covers what runs today, and [server-poc.md](server-poc.md) defines the first measured milestone.

## The goal

An agent, guided by a person, builds and ships a real app with the `road` CLI in one sitting. Two Rails demos set the bar:

- The 2005 "blog in 15 minutes": scaffold posts, add comments, validate, update the page without a reload.
- "Rails 8: The Demo": a blog with a rich-text editor and uploads, authentication from a generator, live updates, a PWA manifest, SQLite in production, and a deploy to a bare server with TLS.

The Road version of the demo ends with one `scp`-able binary and a SQLite file, served from a 1-vCPU box. No application server, runtime or package manager is installed there.

## Why a new framework

Every framework we measured carries design decisions that either stop Spinel from compiling it or make it slow:

- Roda's plugin system defines methods at runtime.
- Sinatra compiles routes with `define_method`.
- Hanami loads code through Zeitwerk and dry-rb containers.
- Rails is all of these at once.

We can patch around single cases (the framework spikes in `notes/` carry such patches), but a compiled framework needs the rules built into its shape. Road starts from those rules. The notes in `notes/` record the measurements behind each decision.

What we measured with Road so far, on one Apple M1 Max core with Spinel `300660eb1`:

| Path | Requests per CPU-second |
| --- | ---: |
| Road on the native event-loop server | 118–126k |
| Hand-written inline handler, same server | 120–129k |
| MummyNG (Nim) | 116k |
| Roda on Iodine, CRuby + YJIT | 45–58k |

The router costs 0.3–0.6 µs per request from 10 up to 1,000 routes.

## Lifecycle

| Stage | Runtime | What runs |
| --- | --- | --- |
| Development | CRuby + YJIT | `road server`: the app through `Road.call(env)` on any Rack server, with code reload, `debug`, `irb` and the Rack ecosystem for tooling only |
| Test | CRuby | `road test`: Minitest against `App.serve`, with no socket needed |
| Check | CRuby and Spinel | `road check`: tests, then a native compile, then the same probe requests on both runtimes, diffed byte for byte |
| Staging, production | Spinel binary | `road build` then `road deploy`: one executable per target with its own HTTP server, plus a SQLite file |

The parity probe is the contract. Code that behaves differently on the two runtimes fails `road check` before it reaches staging. Nothing is "CRuby only" by accident.

## Principles

1. **Plain Ruby, generated instead of metaprogrammed.** Where Rails defines methods at runtime, Road writes them into files at generate time. Examples are typed record classes from the schema, route tables and compiled templates. An agent and a compiler can both read the result.
2. **One source, two runtimes.** No `RUBY_ENGINE` branches in application code. Framework code may branch, always with the CRuby path in the `else`.
3. **Explicit over implicit.** Literal requires, explicit `req` and `res` parameters, an explicit boot file, no autoloading and no global registry.
4. **Small core, literal plugins.** A feature is a module included or extended by name at class level. If you don't include it, it isn't compiled in.
5. **Performance is a feature.** No per-request env Hash on the native path, no allocation the handler doesn't ask for, and a benchmark beside every hot path.
6. **SQLite first, no extra services.** Database, cache, jobs and pub/sub start on SQLite and the filesystem, as Rails 8's Solid libraries do. Other stores come later and are opt-in.
7. **The CLI is the interface.** Every task an agent needs has a noninteractive command with `--json` output and a stable exit code.

## What we borrow

| From | Idea | Road form |
| --- | --- | --- |
| Rails | `new` to deploy in one tool | `road new`, `road generate`, `road db`, `road build`, `road deploy` |
| Rails | Scaffolds and generators that teach by example | Generators write ordinary code that the agent then edits. The generated code always passes `road check` |
| Rails | Migrations and a schema file | Numbered SQL migrations and a dumped `db/schema.sql`. Record classes are generated from the schema |
| Rails | Authentication generator, not a gem | `road generate auth` writes users, sessions and password reset into the app |
| Rails 8 | Solid Cache/Queue/Cable: SQLite instead of Redis | Cache table, job table polled by a worker process, SSE fan-out for live updates |
| Rails 8 | Kamal: deploy to any box over SSH | `road deploy` copies the binary, installs a systemd unit and restarts it. TLS comes from an edge proxy |
| Rails | Hotwire: HTML over the wire | Turbo served as a static asset. Road renders HTML and Turbo Stream responses. No Node toolchain |
| Rails | Conventions and one obvious place for each thing | Fixed layout (below), and a generated `AGENTS.md` that lists each edit point |
| Hanami | Actions as small objects | `class Posts::Show < Road::Action` with `def call(req, res)`. Routes point at actions or at blocks |
| Hanami | Slices as explicit boundaries | `slices/<name>/` with its own routes, actions and views, mounted literally |
| Hanami | Repositories apart from relations and entities | `repos/` hold queries. Records are plain generated classes with no persistence methods |
| Hanami | Settings object, no global state | `config/settings.rb`: a typed object read once at boot from ENV |
| Roda | Routing tree, request passed explicitly | `Road::Router` segment tree, with `req` and `res` passed to every handler |
| Roda | Tiny core, features as plugins | Core is about 600 lines. Sessions, CSRF, JSON and rendering are literal includes |
| Roda | Performance as a design constraint | The benchmark sits beside the feature, and regressions block merges |

What we leave behind, and why:

- **Runtime metaprogramming.** No `method_missing`, `define_method` with blocks or `instance_exec`, because Spinel refuses them.
- **Autoloading.** Spinel resolves requires statically.
- **Rack as the native contract.** The env Hash costs about 40% of request time natively, so Rack remains only as the CRuby adapter.
- **Regexp-based routing.** It is polymorphic and slower than byte matching.

## Application shape

```ruby
# app.rb: the explicit boot file. Every require is literal.
require "road"
require_relative "config/settings"
require_relative "repos/posts"
require_relative "views"
require_relative "actions/posts"

class App < Road
  include Road::Forms
  include Road::Sessions

  get "/", Posts::Index
  get "/posts/:id", Posts::Show
  post "/posts", Posts::Create

  get "/health" do
    text "ok"
  end
end
```

```ruby
# actions/posts.rb
module Posts
  class Show < Road::Action
    def call(req, res)
      post = Repos::Posts.find(req.param("id").to_i)
      return res.not_found unless post
      res.html Views::Posts.show(post)
    end
  end
end
```

Views are ERB files compiled to plain Ruby methods: `views/posts/show.erb` becomes `Views.posts_show(post:)` in `views.rb` (`bin/road-views`, see `lib/road/template.rb`). Spinel cannot `eval` a template at run time, so the build and the dev reloader generate the same file, and tests run against the generated code.

### Layout

    app.rb                       # boot and routes, literal requires only
    config/settings.rb           # typed settings read from ENV once
    actions/<resource>.rb        # Road::Action subclasses
    views/<resource>/*.html.erb  # templates (source)
    views/<resource>.rb          # compiled templates (generated, committed)
    repos/<resource>.rb          # SQL queries returning records
    records/<table>.rb           # record classes generated from db/schema.sql
    db/migrations/NNN_name.sql   # forward migrations
    db/schema.sql                # dumped after each migration
    public/                      # static files, Turbo, manifest.json
    slices/<name>/               # optional bounded areas with the same shape
    test/*_test.rb               # Minitest against App.serve
    probes/requests.txt          # parity requests for road check
    bin/server.rb                # native entry: `migrate`, or `serve` (Road::Server.run(App))
    config.ru                    # CRuby entry: run App
    AGENTS.md                    # edit points and verification commands

## The agentic CLI

| Command | Effect |
| --- | --- |
| `road new PATH` | Create the layout above with a passing `road check` |
| `road generate action\|resource\|scaffold\|model\|migration\|auth NAME [field:type...]` | Write files and literal requires, and print what was written |
| `road db migrate\|rollback\|seed\|schema` | Apply SQL migrations, then regenerate `db/schema.sql` and `records/` |
| `road server` | CRuby development server with reload |
| `road test` | Minitest on CRuby |
| `road check` | Tests, then native compile, then parity diff. Lists each Spinel refusal with file:line and the rule it breaks |
| `road build [--target linux-x86_64]` | Native executable in `build/` |
| `road deploy STAGE` | Guarded SSH deploy (host check, refuse-list, dry run), systemd unit, restart and smoke check |
| `road routes` | The route table |
| `road doctor` | Runtime versions, compiler revision and named checks |

Contract for every command:

- Noninteractive, and `--json` prints one object.
- Exit 0 on success, 1 on a collision or failed check, 2 on invalid usage.
- Generators preflight every destination, refuse to overwrite, and are deterministic: the same input produces the same bytes.
- Every failure names a file and line and suggests the next command.
- `road new` writes `AGENTS.md` into the app. It lists edit points, the Spinel rules and the verification commands, so a fresh agent can work in the app without reading the framework.

## Compiler contract (Spinel rules Road enforces)

Measured on Spinel head `300660eb1`. `road check` reports each of these by name.

- Use literal `require` / `require_relative` only. No absolute paths, autoload or computed requires.
- Load plugins with a literal `include` / `extend` at class level. No runtime plugin registry.
- Don't use `define_method(name, &blk)`, string `eval`/`class_eval`, `instance_exec(x, &blk)`, `method_missing`, `binding`, `Class.new(computed)`, `const_set` in loops, or `class X < DelegateClass(Y)`.
- Store blocks in a plain instance variable of a concrete class and call them as `blk.call(args)`. Class-level ivars widen to a boxed type, which breaks the call once any loaded class defines `method_missing`.
- Never pass a Regexp at a call site that elsewhere gets a String. Prefer byte and index matching.
- `Thread.new` anywhere links the threaded runtime, which costs about 12%. The server scales by forking processes. Use threads only where a handler must block.
- Don't `yield` inside a `fork` block.
- In `if RUBY_ENGINE == "spinel" ... else ... end`, the CRuby path goes in the `else`. Spinel folds the branch before analysis.

## Milestones

| | Milestone | Done when |
| --- | --- | --- |
| M0 | Server PoC ([server-poc.md](server-poc.md)) | A Road + SQLite app passes its k6 thresholds on a 1-vCPU staging box, native and CRuby numbers are recorded, and probes match on both runtimes |
| M1 | `road` CLI and generators | `road new`, `generate action/resource/migration`, `db migrate`, `check` and `build` work, and a generated app passes `road check` |
| M2 | Browser profile | Compiled ERB views, forms, cookies, signed sessions, CSRF, flash, static files with ETag, Turbo |
| M3 | Auth and records | `generate auth`, record classes from the schema, validations, password hashing |
| M4 | Deploy | `road deploy` with guard, systemd, zero-downtime restart and an edge TLS recipe |
| M5 | The demo | An agent builds and deploys the Rails 8 demo equivalent with the CLI, and the session is recorded |
| Later | Live and background | SSE broadcasts, SQLite job queue worker, uploads, rich text, mail |

## Open questions

- Action dispatch: routes that point at many `Road::Action` subclasses make one polymorphic call site. M1 must measure it against block routes on Spinel.
- Template compilation: write our own small ERB compiler, or run Erubi at generate time on CRuby and commit the output.
- Password hashing natively: check Spinel's crypto package for bcrypt or scrypt before M3.
- Linux numbers: all measurements so far are macOS loopback. M0 produces the first Linux ones.
