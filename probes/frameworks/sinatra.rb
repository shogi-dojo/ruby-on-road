require "stringio"
require "sinatra/base"

class HelloApp < Sinatra::Base
  get("/hello/:name") { "Hello, #{params[:name]}!" }
end

["/hello/Ada", "/hello/Grace", "/missing"].each do |path|
  status, _headers, body = HelloApp.call("REQUEST_METHOD" => "GET", "PATH_INFO" => path, "SCRIPT_NAME" => "",
    "QUERY_STRING" => "", "SERVER_NAME" => "localhost", "SERVER_PORT" => "80", "rack.input" => StringIO.new,
    "rack.url_scheme" => "http")
  text = []
  body.each { |part| text << part }
  puts "#{status} #{status == 200 ? text.join : ""}"
end
