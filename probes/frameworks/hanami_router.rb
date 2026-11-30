require "stringio"
require "hanami/router"

APP = Hanami::Router.new do
  get "/hello/:name", to: ->(env) { [200, {"content-type" => "text/plain"}, ["Hello, #{env["router.params"][:name]}!"]] }
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = APP.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "",
    "QUERY_STRING" => "", "rack.input" => StringIO.new)
  puts "#{status} #{status == 200 ? body.join : ""}"
end
