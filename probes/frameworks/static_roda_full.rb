# frozen_string_literal: true

require_relative "static_roda/lib/static_roda"
require_relative "static_roda/lib/static_roda/plugins/default_headers"
require_relative "static_roda/lib/static_roda/plugins/class_level_routing"

SUB_APP = lambda do |env|
  [200, {"content-type" => "text/plain"}, ["sub:#{env["SCRIPT_NAME"]}|#{env["PATH_INFO"]}"]]
end

class TreeApp < StaticRoda
  route do |r|
    r.root { "root" }

    r.get("hello", String) { |name| "Hello, #{name}!" }

    r.on("users") do
      r.is(Integer) do |id|
        r.get { "user:#{id}" }
        r.post do
          r.response.status = 201
          r.response["x-id"] = id.to_s
          r.response.write("updated:#{id}")
          nil
        end
      end
      r.get("list") { "all-users" }
    end

    r.get("tag", :slug) { |slug| "tag:#{slug}" }

    r.on(["alpha", "beta"]) do |which|
      r.is { "choice:#{which}" }
    end

    r.is("multi/seg") { "multi" }

    r.on("slash") do
      r.is("") { "trailing" }
    end

    r.on(method: :put) do
      r.is("putter") { "put-ok" }
    end

    r.on(method: [:delete, :patch]) do
      r.is("mod") { "mod:#{r.request_method}" }
    end

    r.on("cond") do
      r.on(false) { "never" }
      r.on(-> { true }) do
        r.get(true) { "cond-ok" }
      end
    end

    r.get("teapot") do
      r.halt [418, {"content-type" => "text/plain"}, ["teapot"]]
      "unreachable"
    end

    r.get("empty-halt") do
      r.response.status = 204
      r.halt
      "unreachable"
    end

    r.get("redir") do
      r.redirect "/target", 301
      "unreachable"
    end

    r.post("submit") do
      r.redirect
      "unreachable"
    end

    r.on("mounted") do
      r.run(SUB_APP)
    end

    r.on("locked") do
      r.get("secret") { "shh" }
    end

    r.get("locked", "open") { "must-not-reach" }
  end
end

class HeadersApp < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods

  default_headers "content-type" => "text/plain", "x-app" => "static"

  route do |r|
    r.get("ping") { "pong" }
    r.get("json") do
      r.response["content-type"] = "application/json"
      '{"ok":true}'
    end
  end
end

class HeadersSubclassResponseApp < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods

  class Response < StaticRoda::Response
    include StaticRoda::Plugins::DefaultHeaders::ResponseMethods
  end

  default_headers "content-type" => "text/csv"

  route do |r|
    r.get("csv") { "a,b" }
  end

  private

  def _create_response
    Response.new(self)
  end
end

class ClassLevelApp < StaticRoda
  extend StaticRoda::Plugins::DefaultHeaders::ClassMethods
  include StaticRoda::Plugins::DefaultHeaders::InstanceMethods
  extend StaticRoda::Plugins::ClassLevelRouting::ClassMethods
  include StaticRoda::Plugins::ClassLevelRouting::InstanceMethods

  default_headers "content-type" => "text/plain"

  root { "clr-root" }
  get("hello", String) { |name| "Hello, #{name}!" }
  post("items", Integer) { |id| "created #{id}" }
end

class MethodFormApp < StaticRoda
  def route(r)
    r.get("hello", String) { |name| "Method, #{name}!" }
  end
end

def req(app, method, path)
  env = {"REQUEST_METHOD" => method, "PATH_INFO" => path, "SCRIPT_NAME" => ""}
  status, headers, body = app.call(env)
  ct = headers["content-type"] || "-"
  loc = headers["location"] || "-"
  cl = headers["content-length"] || "-"
  extra = headers["x-app"] || headers["x-id"] || "-"
  puts "#{status} ct=#{ct} cl=#{cl} loc=#{loc} x=#{extra} body=#{body.join}"
end

[
  [TreeApp, "GET", "/"],
  [TreeApp, "POST", "/"],
  [TreeApp, "GET", "/hello/Ada"],
  [TreeApp, "GET", "/hello/"],
  [TreeApp, "GET", "/hello/Ada/extra"],
  [TreeApp, "GET", "/hello2/Ada"],
  [TreeApp, "GET", "/users/42"],
  [TreeApp, "POST", "/users/42"],
  [TreeApp, "GET", "/users/abc"],
  [TreeApp, "GET", "/users/42/extra"],
  [TreeApp, "GET", "/users/list"],
  [TreeApp, "GET", "/tag/ruby"],
  [TreeApp, "GET", "/alpha"],
  [TreeApp, "GET", "/beta"],
  [TreeApp, "GET", "/gamma"],
  [TreeApp, "GET", "/multi/seg"],
  [TreeApp, "GET", "/slash/"],
  [TreeApp, "GET", "/slash"],
  [TreeApp, "PUT", "/putter"],
  [TreeApp, "DELETE", "/mod"],
  [TreeApp, "PATCH", "/mod"],
  [TreeApp, "GET", "/cond"],
  [TreeApp, "GET", "/teapot"],
  [TreeApp, "GET", "/empty-halt"],
  [TreeApp, "GET", "/redir"],
  [TreeApp, "POST", "/submit"],
  [TreeApp, "GET", "/mounted/deep/path"],
  [TreeApp, "GET", "/locked/secret"],
  [TreeApp, "GET", "/locked/open"],
  [HeadersApp, "GET", "/ping"],
  [HeadersApp, "GET", "/json"],
  [HeadersSubclassResponseApp, "GET", "/csv"],
  [ClassLevelApp, "GET", "/"],
  [ClassLevelApp, "GET", "/hello/Ada"],
  [ClassLevelApp, "POST", "/items/7"],
  [ClassLevelApp, "GET", "/missing"],
  [MethodFormApp, "GET", "/hello/Grace"]
].each do |app, m, p|
  req(app, m, p)
end
