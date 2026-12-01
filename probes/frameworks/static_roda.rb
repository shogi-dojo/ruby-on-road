# frozen_string_literal: true

require_relative "static_roda/lib/static_roda"

class HelloApp < StaticRoda
  route do |r|
    r.get("hello", String) { |name| "Hello, #{name}!" }
  end
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = HelloApp.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "")
  puts "#{status} #{body.join}"
end
