# Event-loop-only server: never starts a Thread, so Spinel builds it with the
# single-threaded runtime. Scale with WORKERS (forked processes).
#
#   APP=static_roda|inline  PORT=4592  WORKERS=1  ruby server_event.rb
require_relative "http_core"

def accept_loop(server, app)
  event_loop(server, app)
end

run_server
