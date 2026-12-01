# Event-loop-only server: never starts a Thread, so Spinel builds it with the
# single-threaded runtime. Scale with WORKERS (forked processes).
#
#   APP=road|static_roda|inline  BIND=127.0.0.1  PORT=4592  WORKERS=1  ruby server_event.rb
require_relative "http_core"

Road::Server.from_env(bench_handler).run
