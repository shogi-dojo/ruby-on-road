# frozen_string_literal: true

require "json"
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
    200 => "OK", 201 => "Created", 202 => "Accepted", 204 => "No Content", 205 => "Reset Content",
    301 => "Moved Permanently", 302 => "Found", 303 => "See Other", 304 => "Not Modified",
    307 => "Temporary Redirect", 308 => "Permanent Redirect",
    400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found",
    405 => "Method Not Allowed", 406 => "Not Acceptable", 409 => "Conflict", 410 => "Gone",
    413 => "Content Too Large", 415 => "Unsupported Media Type", 418 => "I'm a teapot",
    422 => "Unprocessable Content", 429 => "Too Many Requests",
    500 => "Internal Server Error", 502 => "Bad Gateway", 503 => "Service Unavailable"
  }.freeze
  STATUS_LINES = STATUS_TEXT.to_h { |code, text| [code, "HTTP/1.1 #{code} #{text}\r\n"] }.freeze
  NO_BODY = [204, 205, 304].freeze
  HTML_ESCAPES = {"&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;", "'" => "&#39;"}.freeze
  HTML_SPECIAL = /[&<>"']/
  MIME_TYPES = {
    "html" => "text/html; charset=utf-8", "css" => "text/css; charset=utf-8",
    "js" => "text/javascript; charset=utf-8", "mjs" => "text/javascript; charset=utf-8",
    "json" => "application/json", "txt" => "text/plain; charset=utf-8", "xml" => "application/xml",
    "svg" => "image/svg+xml", "png" => "image/png", "jpg" => "image/jpeg", "jpeg" => "image/jpeg",
    "gif" => "image/gif", "webp" => "image/webp", "avif" => "image/avif", "ico" => "image/x-icon",
    "woff" => "font/woff", "woff2" => "font/woff2", "pdf" => "application/pdf",
    "wasm" => "application/wasm", "map" => "application/json", "webmanifest" => "application/manifest+json"
  }.freeze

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

  # Percent-encodes every byte except A-Z a-z 0-9 - . _ ~ (cookie values).
  def self.escape(str)
    return str if str.match?(/\A[A-Za-z0-9\-._~]*\z/)
    str.b.gsub(/[^A-Za-z0-9\-._~]/) { |c| "%#{c.ord.to_s(16).upcase.rjust(2, "0")}" }.force_encoding(Encoding::UTF_8)
  end

  # Joins a prefix and a pattern: join("/posts", ":id") and join("/posts", "/:id") are
  # "/posts/:id", join("/posts", "") is "/posts" and join("", "") is "/".
  def self.join(prefix, pattern)
    return prefix.empty? ? "/" : prefix if pattern.empty?
    pattern.start_with?("/") ? "#{prefix}#{pattern}" : "#{prefix}/#{pattern}"
  end

  # Escapes & < > " ' for HTML text and attribute values.
# A path segment a :name(int) parameter accepts: 1 to 18 ASCII digits, so the value
# fits a 64-bit Integer on both runtimes.
def self.digits?(str)
  return false if str.empty? || str.length > 18
  str.each_byte { |b| return false if b < 48 || b > 57 }
  true
end

  # A relative file path with no way out of its root: no "..", "." or empty segment,
  # no dotfile, no backslash or NUL.
  def self.safe_path?(path)
    return false if path.empty? || path.include?("\\") || path.include?("\0")
    path.split("/", -1).each { |part| return false if part.empty? || part.start_with?(".") }
    true
  end

  # Loopback, private (RFC 1918, fc00::/7) and link-local addresses: where proxies live.
  def self.proxy_address?(addr)
    a = addr.downcase
    return true if a == "::1" || a == "localhost" || a == "unix" || a.start_with?("127.") || a.start_with?("10.")
    return true if a.start_with?("192.168.") || a.start_with?("169.254.") || a.start_with?("fe80:")
    return true if a.start_with?("fc") || a.start_with?("fd")
    if a.start_with?("172.")
      second = a[4, 3].to_i
      return second >= 16 && second <= 31
    end
    false
  end

  def self.h(value)
    str = value.to_s
    str.match?(HTML_SPECIAL) ? str.gsub(HTML_SPECIAL, HTML_ESCAPES) : str
  end

  # A file from a multipart/form-data body. data holds its bytes (the server caps the
  # body at MAX_BODY, so it is in memory, not a tempfile).
  class Upload
    attr_reader :name, :filename, :content_type, :data

    def initialize(name, filename, content_type, data)
      @name = name
      @filename = filename
      @content_type = content_type
      @data = data
    end

    def size = @data.bytesize

    # Writes the bytes to path and returns path.
    def save(path)
      File.binwrite(path, @data)
      path
    end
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
      @params = @path_params = @query = @form = @headers = @cookies = @uploads = nil
      self
    end

    # Called by the router with the matched route's parameter names and values.
    def route_params(names, values)
      @param_names = names
      @param_values = values
    end

    # Path captures, then urlencoded form fields, then query fields, in one Hash of
    # Strings; on a clash the earlier source wins. Built on first use.
    def params
      @params ||= merged_params
    end

    # Path parameters by name: {"id" => "42"} for "/posts/:id".
    def path_params
      @path_params ||= @param_names ? @param_names.zip(@param_values).to_h : {}
    end

    # A path parameter by name: req.param("id") for "/posts/:id".
    def param(name)
      path_params[name]
    end

    # The body parsed as JSON. Malformed JSON halts with 400.
    def json
      JSON.parse(body)
    rescue JSON::ParserError
      raise Halt.new(400, "Malformed JSON body")
    end

    # Request cookies by name, parsed from the Cookie header on first use.
    def cookies
      @cookies ||= parse_cookies(header("cookie") || "")
    end

    # A urlencoded or multipart form body.
    def form?
      type = header("content-type")
      return false unless type
      type = type.downcase
      type.start_with?("application/x-www-form-urlencoded") || type.start_with?("multipart/form-data")
    end

    def multipart?
      type = header("content-type")
      type ? type.downcase.start_with?("multipart/form-data") : false
    end

    def body
      @body = @env["rack.input"]&.read || "" if @body.nil?
      @body
    end

    def query
      @query ||= Road.parse_pairs(@query_string)
    end

    # The form fields as a Hash of Strings: the urlencoded body, or the text fields of a
    # multipart body (its files are in uploads).
    def form
      return @form if @form
      return @form = Road.parse_pairs(body.dup.force_encoding(Encoding::UTF_8)) unless multipart?
      parse_multipart
      @form
    end

    # The files of a multipart/form-data body by field name, as Road::Upload. A file
    # input left empty (no filename) is not there.
    def uploads
      return @uploads if @uploads
      return @uploads = {} unless multipart?
      parse_multipart
      @uploads
    end

    # The Host header without its port, or the Rack SERVER_NAME; "" when neither is there.
    def host
      value = header("host") || (@env ? @env["SERVER_NAME"] : nil) || ""
      return value[1, value.index("]") - 1] if value.start_with?("[") && value.include?("]")
      colon = value.index(":")
      colon ? value[0, colon] : value
    end

    # The client address as Rack's request.ip finds it: the rightmost X-Forwarded-For
    # entry that is not a private or loopback (proxy) address, else the leftmost, else
    # X-Real-IP, else the Rack REMOTE_ADDR. The native server does not see the socket's
    # peer, so run it behind a proxy that sets these headers (nginx: proxy_add_x_forwarded_for).
    def ip
      forwarded = header("x-forwarded-for")
      if forwarded
        hops = forwarded.split(",").map(&:strip).reject(&:empty?)
        hops.reverse_each { |hop| return hop unless Road.proxy_address?(hop) }
        return hops.first unless hops.empty?
      end
      real = header("x-real-ip")
      return real.strip if real && !real.strip.empty?
      @env ? @env["REMOTE_ADDR"] : nil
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

    def merged_params
      merged = {}
      query.each { |key, value| merged[key] = value }
      form.each { |key, value| merged[key] = value } if form?
      path_params.each { |key, value| merged[key] = value }
      merged
    end

    # Splits a multipart/form-data body at its boundary into form fields and uploads.
    # A malformed body yields what was read before the fault.
    def parse_multipart
      fields = {}
      files = {}
      @form = fields
      @uploads = files
      boundary = Request.boundary(header("content-type") || "")
      return if boundary.empty?
      raw = body.b
      delim = "--#{boundary}".b
      pos = raw.index(delim)
      return unless pos
      pos += delim.bytesize
      while raw[pos, 2] == "\r\n"
        head_end = raw.index("\r\n\r\n", pos + 2)
        break unless head_end
        head = raw[pos + 2, head_end - pos - 2]
        start = head_end + 4
        stop = raw.index("\r\n#{delim}", start)
        break unless stop
        add_part(head, raw[start, stop - start], fields, files)
        pos = stop + 2 + delim.bytesize
      end
    end

    def add_part(head, data, fields, files)
      name = nil
      filename = nil
      type = "application/octet-stream"
      head.force_encoding(Encoding::UTF_8).split("\r\n").each do |line|
        colon = line.index(":")
        next unless colon
        key = line[0, colon].strip.downcase
        value = line[colon + 1, line.length - colon - 1].strip
        if key == "content-disposition"
          name = Request.disposition_param(value, "name")
          filename = Request.disposition_param(value, "filename")
        elsif key == "content-type"
          type = value
        end
      end
      return unless name
      if filename.nil?
        fields[name] = data.force_encoding(Encoding::UTF_8)
      elsif !filename.empty?
        files[name] = Upload.new(name, filename, type, data)
      end
    end

    # The boundary parameter of a multipart Content-Type, unquoted, or "".
    def self.boundary(type)
      at = type.downcase.index("boundary=")
      return "" unless at
      value = type[at + 9, type.length - at - 9]
      semi = value.index(";")
      value = value[0, semi] if semi
      value = value.strip
      value = value[1, value.length - 2] if value.length >= 2 && value.start_with?("\"") && value.end_with?("\"")
      value
    end

    # A quoted or bare parameter of a Content-Disposition value: name="clip" -> "clip".
    # Only the base name of a filename is kept (browsers once sent full paths).
    def self.disposition_param(value, key)
      value.split(";").each do |part|
        part = part.strip
        next unless part.start_with?("#{key}=")
        found = part[key.length + 1, part.length - key.length - 1]
        found = found[1, found.length - 2] if found.length >= 2 && found.start_with?("\"") && found.end_with?("\"")
        if key == "filename"
          cut = [found.rindex("/") || -1, found.rindex("\\") || -1].max
          found = found[cut + 1, found.length - cut - 1] if cut >= 0
        end
        return found
      end
      nil
    end

    def parse_cookies(line)
      line.split(";").each_with_object({}) do |pair, cookies|
        name, value = pair.split("=", 2)
        name = name.strip
        cookies[name] = Road.unescape(value.strip) if value && !name.empty? && !cookies.key?(name)
      end
    end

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
      @cookies = []
      reset
    end

    def reset
      @status = 200
      @body = ""
      @headers.clear
      @cookies.clear unless @cookies.empty?
      self
    end

    # Adds a set-cookie line. The value is percent-encoded; same_site nil omits it.
    def set_cookie(name, value, path: "/", max_age: nil, http_only: true, same_site: "Lax", secure: false)
      line = +"#{Response.header_safe(name)}=#{Road.escape(value)}; Path=#{Response.header_safe(path)}"
      line << "; Max-Age=#{max_age}" if max_age
      line << "; HttpOnly" if http_only
      line << "; SameSite=#{Response.header_safe(same_site)}" if same_site
      line << "; Secure" if secure
      @cookies << line
      nil
    end

    def delete_cookie(name, path: "/")
      set_cookie(name, "", path: path, max_age: 0)
    end

    # The set-cookie lines, in the order added.
    def cookies = @cookies

    def [](name)
      @headers[name.downcase]
    end

    # A name or value with CR or LF raises ArgumentError: it would split the response.
    def []=(name, value)
      @headers[Response.header_safe(name).downcase] = Response.header_safe(value.to_s)
    end

    def self.header_safe(str)
      raise ArgumentError, "CR or LF in a header: #{str.inspect}" if str.include?("\r") || str.include?("\n")
      str
    end

    def html(body) = respond_with("text/html; charset=utf-8", body)
    def json(body) = respond_with("application/json", body) # body is encoded JSON
    def text(body) = respond_with("text/plain", body)
    def file(content_type, body) = respond_with(content_type, body) # body: the file's bytes

    def write(str)
      @body = @body.frozen? ? @body + str : @body << str
      nil
    end

    def redirect(location, status = 302)
      @status = status
      self["location"] = location
      nil
    end

    # Appends the HTTP/1.1 response to out. A HEAD response keeps its content-length
    # and sends no body.
    def write_to(out, head = false)
      out << STATUS_LINES.fetch(@status) { "HTTP/1.1 #{@status} Unknown\r\n" }
      @headers.each { |name, value| out << name << ": " << value << "\r\n" }
      @cookies.each { |line| out << "set-cookie: " << line << "\r\n" } unless @cookies.empty?
      return out << "\r\n" if NO_BODY.include?(@status)
      out << "content-length: " << @body.bytesize.to_s << "\r\n" unless @headers.key?("content-length")
      return out << "\r\n" if head
      out << "\r\n" << @body
    end

    # Rack gets several cookies as one set-cookie value joined by newlines, which
    # Rack servers split back into lines.
    def to_rack(head = false)
      headers = @headers.dup
      headers["set-cookie"] = @cookies.join("\n") unless @cookies.empty?
      return [@status, headers, []] if NO_BODY.include?(@status)
      headers["content-length"] ||= @body.bytesize.to_s
      [@status, headers, head || @body.empty? ? [] : [@body]]
    end

    private

    def respond_with(content_type, body)
      @headers["content-type"] = content_type
      @body = body
      nil
    end
  end

  # Raised by halt, redirect and not_found! to stop a route or filter at once. It is
  # an Exception, not a StandardError, so `rescue => e` in app code lets it through.
  class Halt < Exception
    def initialize(status, body, not_found = false)
      super("halt")
      @status = status
      @body = body
      @not_found = not_found
    end

    def not_found? = @not_found

    # A String body is sent as text (unless a content type is set); a Hash or Array
    # is encoded as JSON, as Roda's json plugin does for r.halt(404, {error: ...}).
    def apply(res)
      res.status = @status if @status
      body = @body
      return unless body
      if body.is_a?(String)
        res.body = body
        res.headers["content-type"] ||= "text/plain"
      else
        res.json(JSON.generate(body))
      end
    end
  end

  # A before or after block, for every path or for those under a prefix. A prefix
  # segment ":name" matches any one segment ("/posts/:id/comments"), ":name(int)" only
  # digits.
  class Filter
    def initialize(prefix, action)
      @prefix = prefix.delete_suffix("/")
      @action = action
      @segments = @prefix.include?("/:") ? @prefix.split("/", -1) : nil
    end

    def call(path)
      @action.call if covers?(path)
    end

    # The same filter for an app mounted under base.
    def under(base) = Filter.new(Road.join(base, @prefix), @action)

    def covers?(path)
      return true if @prefix.empty? || path == @prefix
      return matches?(path.split("/", -1)) if @segments
      path.start_with?(@prefix) && path.getbyte(@prefix.length) == 47 # "/"
    end

    private

    def matches?(parts)
      segments = @segments
      return false if parts.length < segments.length
      segments.each_with_index do |segment, i|
        part = parts[i]
        ok = if !segment.start_with?(":") then segment == part
             elsif segment.end_with?("(int)") then Road.digits?(part)
             else !part.empty?
             end
        return false unless ok
      end
      true
    end
  end

  # An action and the names of the path parameters it receives, in order. method and
  # pattern are kept so mount can add the route to another app.
  class Route
    attr_reader :method, :pattern, :param_names, :action

    def initialize(method, pattern, param_names, action, ints = [])
      @method = method
      @pattern = pattern
      @param_names = param_names
      @action = action
      @ints = ints # positions of :name(int) values, passed to the block as Integers
    end

    def call(req, values)
      req.route_params(@param_names, values)
      return @action.call(*values) if @ints.empty?
      args = values.dup # params keeps the matched Strings
      @ints.each { |i| args[i] = args[i].to_i }
      @action.call(*args)
    end
  end

  class Node
    attr_reader :children, :routes
    attr_accessor :param_child, :int_child, :splat_child

    def initialize
      @children = {}
      @routes = {}
      @param_child = nil
      @int_child = nil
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
    attr_reader :table, :before, :after, :not_found, :error, :default_headers
    attr_accessor :store, :log_requests, :clock

    def initialize
      @root = Node.new
      @table = [] # every Route, in the order added
      @req = Request.new
      @res = Response.new
      @before = []
      @after = []
      @not_found = [] # the last one registered is used
      @error = []
      @store = nil # a SessionStore, set by sessions
      @default_headers = {} # lowercase name => value, set on every response first
      @log_requests = false
      @clock = nil # a block returning seconds as a Float; nil means the monotonic clock
    end

    def add(method, pattern, action)
      segments = pattern.delete_prefix("/").split("/", -1)
      segments = [] if pattern == "/" || pattern.empty?
      names = []
      ints = []
      node = segments.each_with_index.reduce(@root) do |parent, (segment, i)|
        if segment.start_with?(":") && segment.end_with?("(int)") && segment.length > 6
          ints << names.length
          names << segment[1...-5]
          parent.int_child ||= Node.new
        elsif segment.start_with?(":") && segment.length > 1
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
      route = Route.new(method, pattern, names, action, ints)
      @table << route
      node.routes[method] = route
    end

    # The native entry: one request in, the HTTP response appended to out.
    def serve(method, path, query, head, body, out)
      dispatch(@req.reset(method, path, query, head, body), @res.reset).write_to(out, method == "HEAD")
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
      dispatch(req, Response.new).to_rack(req.method == "HEAD")
    end

    private

    def dispatch(req, res)
      start = @log_requests ? now : 0.0
      ctx = CURRENT
      ctx.req = req
      ctx.res = res
      values = []
      store = @store
      ctx.store = store
      ctx.session = nil
      defaults(res) unless @default_headers.empty?
      node = find(req.path, values)
      handle(node, route_for(node, req.method), req, res, values)
      protect(req, res) { @after.each { |filter| filter.call(req.path) } } unless @after.empty?
      protect(req, res) { store.save(ctx) } if store && ctx.session && res.status < 500
      log(req, res, start) if @log_requests
      res
    end

    def now
      clock = @clock
      clock ? clock.call : Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    # One line per request on stdout: "GET /posts/1 200 0.215ms". The duration is
    # whole microseconds, printed as milliseconds with three decimals.
    def log(req, res, start)
      us = ((now - start) * 1_000_000).round
      $stdout.puts "#{req.method} #{req.path} #{res.status} #{us / 1000}.#{(us % 1000).to_s.rjust(3, "0")}ms"
    end

    # Before filters, then the route, 405 or 404. halt stops here; an error answers 500
    # (logged to stderr, the process keeps serving) or whatever the error handler says.
    def handle(node, route, req, res, values)
      @before.each { |filter| filter.call(req.path) } unless @before.empty?
      if route
        returned(res, route.call(req, values))
      elsif node
        res.status = 405
        res["allow"] = node.allow
      else
        missing(res)
      end
    rescue Halt => halt
      halt.apply(res)
      protect(req, res) { missing(res) } if halt.not_found?
    rescue StandardError => e
      failed(req, res, e)
    end

    # HEAD falls back to the GET route.
    def route_for(node, method)
      return nil unless node
      route = node.routes[method]
      return route if route || method != "HEAD"
      node.routes["GET"]
    end

    def missing(res)
      res.status = 404
      returned(res, @not_found.last.call) unless @not_found.empty?
    end

    # A route, not_found or error block that returns a Hash or Array and wrote no body
    # answers it as JSON, like Roda's json plugin. Other return values are ignored.
    def returned(res, value)
      return unless value.is_a?(Hash) || value.is_a?(Array)
      res.json(JSON.generate(value)) if res.body.empty?
    end

    # Runs a handler or after filter: halt applies, an error goes to failed.
    def protect(req, res)
      yield
    rescue Halt => halt
      halt.apply(res)
    rescue StandardError => e
      failed(req, res, e)
    end

    def failed(req, res, error)
      $stderr.puts "#{req.method} #{req.path}: #{error.message} (#{error.class})"
      res.reset
      defaults(res) unless @default_headers.empty?
      res.status = 500
      return res.text("Internal Server Error") if @error.empty?
      returned(res, @error.last.call(error))
    rescue Halt => halt
      halt.apply(res)
    rescue StandardError => e
      $stderr.puts "#{req.method} #{req.path}: error handler: #{e.message} (#{e.class})"
      res.reset
      defaults(res) unless @default_headers.empty?
      res.status = 500
      res.text "Internal Server Error"
    end

    # The default_headers, before anything else writes the response, so a route can
    # still change them. failed puts them back after it resets the response.
    def defaults(res)
      headers = res.headers
      @default_headers.each { |name, value| headers[name] = value }
    end

    def find(path, values)
      return nil unless path.start_with?("/")
      segments = path == "/" ? [] : path[1..].split("/", -1)
      return @root if segments.empty? && @root.routes?
      return splat(@root, segments, 0, values) if segments.empty?
      match(@root, segments, 0, values)
    end

    # Static first, then :name(int) for digits, then :param, then *splat; a branch
    # that dead-ends gives its captured values back and the next kind is tried.
    def match(node, segments, i, values)
      return (node.routes? ? node : nil) if i == segments.length
      segment = segments[i]
      if (static = node.children[segment]) && (found = match(static, segments, i + 1, values))
        return found
      end
      if node.int_child && Road.digits?(segment)
        values << segment
        found = match(node.int_child, segments, i + 1, values)
        return found if found
        values.pop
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

  # Where session data lives between requests. Road keeps only this hook, so an app
  # without sessions links no crypto; lib/road/session.rb has the signed-cookie store.
  # load returns the session Hash (String keys and values) for the request in flight
  # and save writes it back into the response.
  class SessionStore
    def load(ctx) = {}
    def save(ctx) = nil
  end

  # The request in flight and its response. A Road process serves one request at a
  # time (each native worker is a single-threaded event loop), so one context per
  # process is enough, and the helpers below reach it without a receiver.
  class Context
    attr_accessor :req, :res, :store, :session, :session_json

    def initialize
      @req = Request.new
      @res = Response.new
      @store = nil
      @session = nil
      @session_json = ""
    end
  end

  CURRENT = Context.new

  # Route blocks are written in the app's class body, so self in them is the app
  # class: these class methods are what a block calls as params, json, halt...
  class << self
    def router = @router ||= Router.new

    # Routes: get "/posts/:id" do |id| ... end. Inside on, patterns are relative to
    # its prefix, and an empty pattern is the prefix itself.
    def get(pattern = "", &action) = router.add("GET", scoped(pattern), action)
    def post(pattern = "", &action) = router.add("POST", scoped(pattern), action)
    def put(pattern = "", &action) = router.add("PUT", scoped(pattern), action)
    def patch(pattern = "", &action) = router.add("PATCH", scoped(pattern), action)
    def delete(pattern = "", &action) = router.add("DELETE", scoped(pattern), action)
    def head(pattern = "", &action) = router.add("HEAD", scoped(pattern), action)
    def options(pattern = "", &action) = router.add("OPTIONS", scoped(pattern), action)

    # Nesting, resolved at boot into plain patterns:
    #   on "/posts" do
    #     get do ... end            # GET /posts
    #     get ":id" do |id| ... end # GET /posts/:id
    #   end
    def on(prefix)
      outer = @prefix || ""
      @prefix = scoped(prefix).delete_suffix("/")
      yield
      @prefix = outer
      nil
    end

    # Adds another Road app's routes and filters under prefix. Its not_found and
    # error handlers are not used: the mounting app's handle every request.
    def mount(prefix, app)
      base = scoped(prefix).delete_suffix("/")
      app.router.table.each do |route|
        router.add(route.method, Road.join(base, route.pattern == "/" ? "" : route.pattern), route.action)
      end
      app.router.before.each { |filter| router.before << filter.under(base) }
      app.router.after.each { |filter| router.after << filter.under(base) }
      nil
    end

    # Filters and handlers. before/after run in declaration order for every request
    # under prefix (inside on, under its prefix), 404s included; after runs even when
    # the route halted or failed. not_found and error: the last one registered is used.
    def before(prefix = "", &action) = router.before << Filter.new(scoped(prefix), action)
    def after(prefix = "", &action) = router.after << Filter.new(scoped(prefix), action)
    def not_found(&action) = router.not_found << action

    # Headers every response starts with, 404, 405 and 500 included:
    #   default_headers "x-frame-options" => "DENY", "x-content-type-options" => "nosniff"
    # A route, filter or handler may overwrite or delete them. Calling it again adds to
    # (or replaces) earlier ones. A mounted app's default_headers are not used.
    def default_headers(headers)
      defaults = router.default_headers
      headers.each do |name, value|
        defaults[Response.header_safe(name).downcase] = Response.header_safe(value.to_s)
      end
      nil
    end

    # Serves the files under root at prefix: static "/assets", "public" answers
    # GET /assets/app.css from public/app.css (HEAD too). Only regular files; a path
    # with a "..", "." or empty segment, a backslash or a NUL is a 404, and so are
    # dotfiles. Content-Type comes from the extension (MIME_TYPES, else
    # application/octet-stream). Behind a proxy or CDN, let that serve them instead.
    def static(prefix, root, cache_control: "public, max-age=3600")
      dir = root.delete_suffix("/")
      get(Road.join(prefix, "*file")) { |file| send_file(dir, file, cache_control) }
    end

    # The response for one file under dir, or not_found!.
    def send_file(dir, file, cache_control)
      not_found! unless Road.safe_path?(file)
      full = "#{dir}/#{file}"
      not_found! unless File.file?(full)
      dot = file.rindex(".")
      ext = dot ? file[dot + 1, file.length - dot - 1].downcase : ""
      res = CURRENT.res
      res["cache-control"] = cache_control if cache_control
      res.file(MIME_TYPES[ext] || "application/octet-stream", File.binread(full).force_encoding(Encoding::UTF_8))
    end
    def error(&action) = router.error << action

    # Logs one line per request to stdout, after the response is complete:
    #   GET /posts/1 200 0.215ms
    # Off by default. The optional block replaces the monotonic clock (seconds as a
    # Float), which makes the durations reproducible in tests.
    def log_requests(&clock)
      router.log_requests = true
      router.clock = clock
      nil
    end

    # Entries: serve for tests and the native path, call for Rack, handler for Road::Server.
    def serve(method, path, query, head, body, out) = router.serve(method, path, query, head, body, out)
    def call(env) = router.call(env)
    def handler = router

    # The request in flight.
    def req = CURRENT.req
    def params = CURRENT.req.params
    def json_body = CURRENT.req.json
    def cookie(name) = CURRENT.req.cookies[name]
    def cookies = CURRENT.req.cookies
    def query = CURRENT.req.query
    def form = CURRENT.req.form
    # A file from a multipart form (Road::Upload: filename, content_type, data, save), or nil.
    def upload(name) = CURRENT.req.uploads[name]
    def uploads = CURRENT.req.uploads
    def body = CURRENT.req.body
    def header(name) = CURRENT.req.header(name)
    def path = CURRENT.req.path
    def host = CURRENT.req.host
    def ip = CURRENT.req.ip

    # The session Hash (String keys and values), loaded on first use. Needs a store:
    # require lib/road/session.rb and call sessions(secret: ...) in the app.
    def session
      ctx = CURRENT
      current = ctx.session
      return current if current
      store = ctx.store
      raise ArgumentError, "sessions are off: call sessions(secret: ...) in the app" unless store
      ctx.session = store.load(ctx)
    end

    def request_method = CURRENT.req.method

    # Its response.
    def res = CURRENT.res
    def text(body) = CURRENT.res.text(body)
    def html(body) = CURRENT.res.html(body)
    # A String is sent as already-encoded JSON; anything else goes through JSON.generate.
    def json(value) = CURRENT.res.json(value.is_a?(String) ? value : JSON.generate(value))
    def status(code) = CURRENT.res.status = code
    def content_type(type) = CURRENT.res["content-type"] = type
    def set_header(name, value) = CURRENT.res[name] = value

    def set_cookie(name, value, path: "/", max_age: nil, http_only: true, same_site: "Lax", secure: false)
      CURRENT.res.set_cookie(name, value, path: path, max_age: max_age, http_only: http_only,
                                          same_site: same_site, secure: secure)
    end

    def delete_cookie(name, path: "/") = CURRENT.res.delete_cookie(name, path: path)

    # Stopping early: the response is sent as it stands, after filters still run.
    def halt(status = nil, body = nil) = raise(Halt.new(status, body))
    def not_found! = raise(Halt.new(404, nil, true))

    def redirect(location, status = 302)
      CURRENT.res.redirect(location, status)
      raise Halt.new(nil, nil)
    end

    private

    def scoped(pattern) = Road.join(@prefix || "", pattern)
  end
end
