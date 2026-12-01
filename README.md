# Ruby on Road

A blueprint for a modular Ruby web framework built on Roda and Sequel. Develop and test the app on CRuby. Compile its production entry point with Spinel when the app's exercised paths pass the same checks.

## Hello example

examples/hello/app.rb declares Sinatra-style routes on Roda through its class_level_routing plugin. It needs no database. From the repository root, start it with:

    bundle exec iodine -w 1 -t 1 -b 127.0.0.1 -p 4567 examples/hello/config.ru

Then `curl -i http://127.0.0.1:4567/hello/Ada` returns `Hello, Ada!`. Any other name changes the greeting, and an unknown path returns 404. Add a route with one more class-level line, for example `get("bye", String) { |name| "Bye, #{name}!" }`. examples/hello/probe.rb issues the same requests directly without a server. bin/probe runs it on CRuby and as a native executable, and checks the app over HTTP.

## Application layout

The proposed generator owns this initial layout. Application code stays ordinary Ruby.

    app.rb                     # explicit boot and Roda routing tree
    routes/answers.rb          # feature routes, loaded literally by app.rb
    models/answer.rb           # optional Sequel model
    db/migrations/001_answers.rb
    test/answers_test.rb
    config.ru                  # Rack host, run the app
    config.nru                 # NeoRack host, run the same app
    bin/road                   # development commands
    bin/server.rb              # production build entry
    spin.toml                  # declares the server target
    AGENTS.md                  # edit points and verification commands

Open the database explicitly at server startup. A routing-only test can load a Roda app without opening SQLite. For a worked request, GET /answer matches the answers branch, which reads the seeded row from the Sequel answers dataset and returns its value as plain text. Both server entry points load the same boot file. The first executable example lives in the compatibility probes.

## Components and delivery order

1. Verify Roda routing, SQLite via Sequel, Rack hosting and native compilation independently. Pin the compiler and test the compiled executable. Use explicit requires as in japan_dojo_games/jd, shared runtime checks as in jisho/jb, and isolate any future native bindings as in telethon.rb.
2. Generate the smallest verified app. Keep boot, routing, persistence and development commands separately loadable. Use SQLite locally and qualify PostgreSQL next. Track migrations in source control. If compatibility needs a patch, reduce it to a reproducer before maintaining a public upstream fork. Roda is pinned to [shogi-dojo/roda](https://github.com/shogi-dojo/roda/tree/spinel-compat), whose spinel-compat branch loads only the Rack files Roda uses and defines its header constants literally. Roda's own 2,023 core and plugin specs pass on that branch.
3. Add a browser profile with Tilt/Erubi rendering, Forme forms, encrypted sessions, CSRF protection and Rodauth. Add assets alongside the first rendered UI.
4. Introduce mail, background jobs and storage as independently enabled features. Use direct NeoRack event handlers for streaming and evaluate WebSockets and SSE when a feature needs them.

The [Roda–Sequel starter](https://github.com/jeremyevans/roda-sequel-stack) supplies the routing and persistence conventions. [Jeremy Evans's libraries](https://github.com/jeremyevans) cover browser features. [Rails](https://github.com/rails/rails) and [Hanakai](https://hanakai.org/status) inform the component boundaries. [Iodine](https://github.com/boazsegev/iodine) hosts Rack and [NeoRack](https://github.com/boazsegev/neorack) apps. Its C reactor handles network I/O outside CRuby's GVL. Spinel's worker count controls a separate experiment in parallel Ruby computation.

## Proposed CLI contract

| Command | Effect |
| --- | --- |
| road new PATH | Create the layout above inside a new directory. |
| road generate route NAME | Create routes/NAME.rb and test/NAME_test.rb and insert one literal require into app.rb. |
| road generate migration NAME | Create db/migrations/NNN_NAME.rb using the next sequence number. |
| road doctor --json | Print one JSON object with runtime versions and named checks with status and diagnostic fields. |

Commands are noninteractive. Generator names use lowercase snake case. Preflight all destinations and report conflicting paths before writing. A repeat invocation reports a collision and preserves existing files. Exit 0 indicates success, 1 a collision or failed check, and 2 invalid usage. Generators are planned for the next milestone.

## Reproduce the probes

Use Ruby 4.0.10, Bundler 4.1.0, Python 3.9+, a C toolchain and SQLite development headers. Follow the upstream [Spinel build instructions](https://github.com/matz/spinel/tree/719eae49) at commit `719eae492d8d52dd29a8b9767ffb9405f66a9784`. Build the compiler and its runtime packages from that checkout. Set SPINEL_ROOT to its absolute directory (default is a sibling checkout named spinel).

    bundle install
    bin/probe

The JSON report includes compiler and runtime results. Raw logs and binaries live in build/. Compilation has a 30-second budget per fixture. A timeout means the path remains unverified on that machine. Native SQLite uses Spinel's bundled sqlite3 package.

### Server fixtures

Both probes/app/config.ru and probes/app/config.nru run the same booted Roda application on Iodine 0.8.7. The NeoRack configuration also maps /stream directly to an event handler. The HTTP checks cover a database-backed GET, a missing route, POST body echo, content type, and graceful shutdown. The native HTTP control uses the pinned Spinel checkout's WEBrick example. Inspect build/*.server.log for listener and worker diagnostics.

The example uses an in-memory database seeded per worker for repeatability. An application should inject its configured database during boot and apply migrations as a separate command. To add a probe route, edit probes/app/app.rb and place its feature logic under probes/app/routes/. Exercise it through both server configs with bin/probe.

For the future generated app, Spinel discovers executable targets in bin/*.rb. A minimal spin.toml contains a package name and version, and `spin build server` selects bin/server.rb. The compiled server target remains gated by a passing integrated route and an HTTP transport.

## Reading the results

See [the measured compatibility matrix](BASELINE.md) for the first run. To keep a new report, redirect the JSON output, for example `bin/probe > report.json`. The command exits nonzero if a CRuby check or a previously verified native SQLite, startup, or CPU check fails. Exploratory compiler failures and timeouts remain visible in the report. Each server binds to loopback and shuts down before the next check begins.
