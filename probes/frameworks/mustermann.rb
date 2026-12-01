# Mustermann patterns with a hand-written dispatcher (no framework).
require "mustermann"
require "mustermann/sinatra" # literal: Spinel cannot load a computed pattern type

HELLO = Mustermann.new("/hello/:name")

APP = lambda do |env|
  if (params = HELLO.params(env["PATH_INFO"]))
    [200, {"content-type" => "text/plain"}, ["Hello, #{params["name"]}!"]]
  else
    [404, {"content-type" => "text/plain"}, []]
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = APP.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "")
  puts "#{status} #{body.join}"
end
