# frozen_string_literal: true

require_relative "road/version"

# Road: a small web framework that runs on CRuby and compiles natively with Spinel.
#
#   class App < Road
#     get "/hello/:name" do |name|
#       text "Hello, #{name}!"
#     end
#   end
#
# Routes live in a segment tree: static segments beat :params, which beat a trailing
# *splat, with backtracking when a branch dead-ends. Unknown paths answer 404, known
# paths with another method 405 and an Allow header. Road.call(env) is the Rack
# adapter for CRuby; Road::Server (lib/road/server.rb) serves the native binary.
class Road
  STATUS_TEXT = {
    200 => "OK", 201 => "Created", 204 => "No Content", 205 => "Reset Content",
    301 => "Moved Permanently", 302 => "Found", 303 => "See Other", 304 => "Not Modified",
    307 => "Temporary Redirect", 308 => "Permanent Redirect",
    400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
    405 => "Method Not Allowed", 422 => "Unprocessable Content",
    500 => "Internal Server Error", 503 => "Service Unavailable"
  }.freeze
  STATUS_LINES = STATUS_TEXT.to_h { |code, text| [code, "HTTP/1.1 #{code} #{text}\r\n"] }.freeze
  NO_BODY = [204, 205, 304].freeze
  HTML_ESCAPES = {"&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;", "'" => "&#39;"}.freeze
  HTML_SPECIAL = /[&<>"']/

  # Decodes "+" and "%XX" (query and form encoding) into a UTF-8 String.
  def self.unescape(str)
    return str unless str.include?("%") || str.include?("+")
    str.b.tr("+", " ").gsub(/%\h\h/) { |escape| escape[1, 2].hex.chr }.force_encoding(Encoding::UTF_8)
  end

  # Parses "a=1&b=two+words" into {"a" => "1", "b" => "two words"}. A key without "="
  # maps to "", and a later duplicate wins.
  def self.parse_pairs(str)
    str.split("&").each_with_object({}) do |pair, params|
      next if pair.empty?
      key, value = pair.split("=", 2)
      params[unescape(key)] = unescape(value || "")
    end
  end

  # Escapes & < > " ' for HTML text and attribute values.
  def self.h(value)
    str = value.to_s
    str.match?(HTML_SPECIAL) ? str.gsub(HTML_SPECIAL, HTML_ESCAPES) : str
  end

  class Request
    attr_reader :method, :path, :query_string, :env

    def initialize
      reset("GET", "/", "", "", "")
    end

    # Requests are reused: the native server keeps one per process.
    def reset(method, path, query_string, head, body, env = nil)
      @method = method
      @path = path
      @query_string = query_string
      @head = head
      @body = body
      @env = env
      @param_names = @param_values = nil
      @params = @query = @form = @headers = nil
      self
    end

    # Called by the router with the matched route's parameter names and values.
    def route_params(names, values)
      @param_names = names
      @param_values = values
    end

    # Path parameters by name: {"id" => "42"} for "/posts/:id". Built on first use.
    def params
      @params ||= @param_names ? @param_names.zip(@param_values).to_h : {}
    end

    # A path parameter by name: req.param("id") for "/posts/:id".
    def param(name)
      params[name]
    end

    def body
      @body = @env["rack.input"]&.read || "" if @body.nil?
      @body
    end

    def query
      @query ||= Road.parse_pairs(@query_string)
    end

    # The application/x-www-form-urlencoded body as a Hash of Strings.
    def form
      @form ||= Road.parse_pairs(body.dup.force_encoding(Encoding::UTF_8))
    end

    def header(name)
      key = name.downcase
      return rack_header(key) if @env
      headers[key]
    end

    # Request headers by lowercase name, parsed on first use.
    def headers
      @headers ||= @head.split("\r\n").each_with_object({}) do |line, headers|
        name, value = line.split(":", 2)
        headers[name.strip.downcase] = value.strip if value
      end
    end

    private

    def rack_header(key)
      case key
      when "content-type" then @env["CONTENT_TYPE"]
      when "content-length" then @env["CONTENT_LENGTH"]
      else @env["HTTP_#{key.upcase.tr("-", "_")}"]
      end
    end
  end

  class Response
    attr_accessor :status, :body
    attr_reader :headers

    def initialize
      @headers = {}
      reset
    end

    def reset
      @status = 200
      @body = ""
      @headers.clear
      self
    end

    def [](name)
      @headers[name.downcase]
    end

    def []=(name, value)
      @headers[name.downcase] = value.to_s
    end

    def html(body) = respond_with("text/html; charset=utf-8", body)
    def json(body) = respond_with("application/json", body) # body is encoded JSON
    def text(body) = respond_with("text/plain", body)

    def write(str)
      @body = @body.frozen? ? @body + str : @body << str
      nil
    end

    def redirect(location, status = 302)
      @status = status
      self["location"] = location
      nil
    end

    # Appends the HTTP/1.1 response to out.
    def write_to(out)
      out << STATUS_LINES.fetch(@status) { "HTTP/1.1 #{@status} Unknown\r\n" }
      @headers.each { |name, value| out << name << ": " << value << "\r\n" }
      return out << "\r\n" if NO_BODY.include?(@status)
      out << "content-length: " << @body.bytesize.to_s << "\r\n" unless @headers.key?("content-length")
      out << "\r\n" << @body
    end

    def to_rack
      headers = @headers.dup
      return [@status, headers, []] if NO_BODY.include?(@status)
      headers["content-length"] ||= @body.bytesize.to_s
      [@status, headers, @body.empty? ? [] : [@body]]
    end

    private

    def respond_with(content_type, body)
      @headers["content-type"] = content_type
      @body = body
      nil
    end
  end

  # An action and the names of the path parameters it receives, in order.
  class Route
    attr_reader :param_names

    def initialize(param_names, action)
      @param_names = param_names
      @action = action
    end

    def call(req, values)
      req.route_params(@param_names, values)
      @action.call(*values)
    end
  end

  class Node
    attr_reader :children, :routes
    attr_accessor :param_child, :splat_child

    def initialize
      @children = {}
      @routes = {}
      @param_child = nil
      @splat_child = nil
    end

    def child(segment)
      @children[segment] ||= Node.new
    end

    def routes?
      !@routes.empty?
    end

    def allow
      @routes.keys.join(", ")
    end
  end

  class Router
    def initialize
      @root = Node.new
      @req = Request.new
      @res = Response.new
    end

    def add(method, pattern, action)
      segments = pattern.delete_prefix("/").split("/", -1)
      segments = [] if pattern == "/" || pattern.empty?
      names = []
      node = segments.each_with_index.reduce(@root) do |parent, (segment, i)|
        if segment.start_with?(":") && segment.length > 1
          names << segment[1..]
          parent.param_child ||= Node.new
        elsif segment.start_with?("*") && segment.length > 1
          raise ArgumentError, "*splat segment must be trailing" unless i == segments.length - 1
          names << segment[1..]
          parent.splat_child ||= Node.new
        else
          parent.child(segment)
        end
      end
      node.routes[method] = Route.new(names, action)
    end

    # The native entry: one request in, the HTTP response appended to out.
    def serve(method, path, query, head, body, out)
      dispatch(@req.reset(method, path, query, head, body), @res.reset).write_to(out)
    end

    # Road::Server's handler interface (lib/road/server.rb); head is the raw header block.
    def respond(method, target, head, body, out)
      path, query = target.split("?", 2)
      serve(method, path, query || "", head, body, out)
    end

    # The Rack entry, for CRuby servers.
    def call(env)
      req = Request.new.reset(env["REQUEST_METHOD"] || "GET", env["PATH_INFO"] || "/",
                              env["QUERY_STRING"] || "", "", nil, env)
      dispatch(req, Response.new).to_rack
    end

    private

    def dispatch(req, res)
      CURRENT.req = req
      CURRENT.res = res
      values = []
      node = find(req.path, values)
      route = node&.routes&.[](req.method)
      if route
        run(route, req, res, values)
      elsif node
        res.status = 405
        res["allow"] = node.allow
      else
        res.status = 404
      end
      res
    end

    # An action that raises answers 500 and is logged to stderr; the process keeps serving.
    def run(route, req, res, values)
      route.call(req, values)
    rescue StandardError => e
      $stderr.puts "#{req.method} #{req.path}: #{e.message} (#{e.class})"
      res.reset
      res.status = 500
      res.text "Internal Server Error"
    end

    def find(path, values)
      return nil unless path.start_with?("/")
      segments = path == "/" ? [] : path[1..].split("/", -1)
      return @root if segments.empty? && @root.routes?
      return splat(@root, segments, 0, values) if segments.empty?
      match(@root, segments, 0, values)
    end

    # Static first, then :param, then *splat; a branch that dead-ends gives its
    # captured values back and the next kind is tried.
    def match(node, segments, i, values)
      return (node.routes? ? node : nil) if i == segments.length
      segment = segments[i]
      if (static = node.children[segment]) && (found = match(static, segments, i + 1, values))
        return found
      end
      if node.param_child && !segment.empty?
        values << segment
        found = match(node.param_child, segments, i + 1, values)
        return found if found
        values.pop
      end
      splat(node, segments, i, values)
    end

    def splat(node, segments, i, values)
      rest = node.splat_child
      return nil unless rest&.routes?
      values << segments[i..].join("/")
      rest
    end
  end

  # The request in flight and its response. A Road process serves one request at a
  # time (each native worker is a single-threaded event loop), so one context per
  # process is enough, and the helpers below reach it without a receiver.
  class Context
    attr_accessor :req, :res

    def initialize
      @req = Request.new
      @res = Response.new
    end
  end

  CURRENT = Context.new

  # Route blocks are written in the app's class body, so self in them is the app
  # class: these class methods are what a block calls as params, json, halt...
  class << self
    def router = @router ||= Router.new

    # Routes: get "/posts/:id" do |id| ... end
    def get(pattern, &action) = router.add("GET", pattern, action)
    def post(pattern, &action) = router.add("POST", pattern, action)
    def put(pattern, &action) = router.add("PUT", pattern, action)
    def patch(pattern, &action) = router.add("PATCH", pattern, action)
    def delete(pattern, &action) = router.add("DELETE", pattern, action)
    def head(pattern, &action) = router.add("HEAD", pattern, action)
    def options(pattern, &action) = router.add("OPTIONS", pattern, action)

    # Entries: serve for tests and the native path, call for Rack, handler for Road::Server.
    def serve(method, path, query, head, body, out) = router.serve(method, path, query, head, body, out)
    def call(env) = router.call(env)
    def handler = router

    # The request in flight.
    def req = CURRENT.req
    def params = CURRENT.req.params
    def query = CURRENT.req.query
    def form = CURRENT.req.form
    def body = CURRENT.req.body
    def header(name) = CURRENT.req.header(name)
    def path = CURRENT.req.path
    def request_method = CURRENT.req.method

    # Its response.
    def res = CURRENT.res
    def text(body) = CURRENT.res.text(body)
    def html(body) = CURRENT.res.html(body)
    def json(body) = CURRENT.res.json(body)
    def status(code) = CURRENT.res.status = code
    def content_type(type) = CURRENT.res["content-type"] = type
    def set_header(name, value) = CURRENT.res[name] = value
  end
end
