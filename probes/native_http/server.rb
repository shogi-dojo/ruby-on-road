# Minimal HTTP/1.1 keep-alive server in plain Ruby, for CRuby and Spinel native.
# LOOP=thread (default): one thread per connection; Spinel runs threads on all cores
# with no GVL. LOOP=event: one IO.select loop. WORKERS > 1 forks processes.
#
#   APP=static_roda|inline  LOOP=thread|event  PORT=4592  WORKERS=1  ruby server.rb
require_relative "http_core"

def accept_loop(server, app)
  return event_loop(server, app) if ENV["LOOP"] == "event"
  while true
    sock = server.accept
    Thread.new(sock) { |s| serve(s, app) }
  end
end

run_server
