# Mustermann's regexp pattern type: no AST translators, so no DelegateClass.
require "mustermann"
require "mustermann/regular" # literal: Spinel cannot load a computed pattern type

# A String source: Spinel types the pattern argument as String.
HELLO = Mustermann.new("/hello/(?<name>[^/]+)", type: :regexp)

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
