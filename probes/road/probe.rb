# frozen_string_literal: true

require "stringio"
require_relative "lib/road"

class ProbeApp < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end

  get "/greet" do |req, res|
    q = req.query
    res.text "#{q["greeting"] || "Hello"}, #{q["name"] || "world"}!"
  end

  get "/users/:uid/posts/:pid" do |_req, res, uid, pid|
    res.text "user=#{uid} post=#{pid}"
  end

  get "/hdr" do |req, res|
    res["x-echo"] = req.header("x-token") || "none"
    res.text "tok=#{req.header("X-Token") || "none"}"
  end

  post "/echo" do |req, res|
    res.text req.body
  end
end

def show_serve(label, method, path, query = "", head = "", body = "")
  raw = ProbeApp.serve(method, path, query, head, body, +"")
  sep = raw.index("\r\n\r\n")
  head_part = raw[0, sep]
  body_part = raw[sep + 4, raw.bytesize - sep - 4]
  first_line = head_part[0, head_part.index("\r\n")]
  allow = nil
  head_part.split("\r\n").each do |line|
    allow = line if line.start_with?("allow:") || line.start_with?("x-echo:")
  end
  extra = allow ? " [#{allow}]" : ""
  puts "#{label}: #{first_line}#{extra} | #{body_part}"
end

show_serve("serve GET /hello/Ada", "GET", "/hello/Ada")
show_serve("serve GET /hello/Grace", "GET", "/hello/Grace")
show_serve("serve GET /missing", "GET", "/missing")
show_serve("serve GET /greet", "GET", "/greet", "greeting=Hi+there%21&name=Alan")
show_serve("serve GET /users/42/posts/7", "GET", "/users/42/posts/7")
show_serve("serve GET /hdr", "GET", "/hdr", "", "Host: localhost\r\nX-Token:  secret-123 ")
show_serve("serve POST /echo", "POST", "/echo", "", "Content-Length: 7", "hi road")
show_serve("serve DELETE /echo", "DELETE", "/echo")

def show_rack(label, env)
  status, headers, parts = ProbeApp.call(env)
  body = +""
  parts.each { |p| body << p }
  extra = headers["allow"] ? " [allow: #{headers["allow"]}]" : (headers["x-echo"] ? " [x-echo: #{headers["x-echo"]}]" : "")
  puts "#{label}: #{status}#{extra} | #{body}"
end

show_rack("rack GET /hello/Ada", {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/hello/Ada", "QUERY_STRING" => ""})
show_rack("rack GET /missing", {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/missing", "QUERY_STRING" => ""})
show_rack("rack GET /greet", {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/greet", "QUERY_STRING" => "greeting=Hey&name=Ada"})
show_rack("rack GET /hdr", {"REQUEST_METHOD" => "GET", "PATH_INFO" => "/hdr", "QUERY_STRING" => "", "HTTP_X_TOKEN" => "rack-tok"})
show_rack("rack POST /echo", {"REQUEST_METHOD" => "POST", "PATH_INFO" => "/echo", "QUERY_STRING" => "", "rack.input" => StringIO.new("rack body")})
show_rack("rack DELETE /echo", {"REQUEST_METHOD" => "DELETE", "PATH_INFO" => "/echo", "QUERY_STRING" => ""})
