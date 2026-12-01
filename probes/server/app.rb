# Server under test for probes/server/check.rb: a Road app on Road::Server.
#
#   PORT=4600 IDLE_TIMEOUT=1 ruby probes/server/app.rb
#   $SPINEL_ROOT/bin/spinel --strict-require probes/server/app.rb -o build/server-app
require_relative "../../lib/road"
require_relative "../../lib/road/server"

class LimitsApp < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end

  post "/echo" do |req, res|
    res.text "#{req.body.bytesize} bytes"
  end
end

Road::Server.from_env(LimitsApp.handler).run
