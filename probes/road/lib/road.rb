# frozen_string_literal: true

# Road: a typed-core web framework for CRuby and Spinel native compilation.
# Routes take typed request fields directly (no Rack env Hash on the native path),
# with a thin Road.call(env) Rack adapter for config.ru / Iodine / Puma.
class Road
  STATUS_LINES = {
    200 => "HTTP/1.1 200 OK\r\n", 201 => "HTTP/1.1 201 Created\r\n", 204 => "HTTP/1.1 204 No Content\r\n",
    205 => "HTTP/1.1 205 Reset Content\r\n", 301 => "HTTP/1.1 301 Moved Permanently\r\n",
    302 => "HTTP/1.1 302 Found\r\n", 303 => "HTTP/1.1 303 See Other\r\n", 304 => "HTTP/1.1 304 Not Modified\r\n",
    307 => "HTTP/1.1 307 Temporary Redirect\r\n", 308 => "HTTP/1.1 308 Permanent Redirect\r\n",
    400 => "HTTP/1.1 400 Bad Request\r\n", 401 => "HTTP/1.1 401 Unauthorized\r\n",
    403 => "HTTP/1.1 403 Forbidden\r\n", 404 => "HTTP/1.1 404 Not Found\r\n",
    405 => "HTTP/1.1 405 Method Not Allowed\r\n", 422 => "HTTP/1.1 422 Unprocessable Content\r\n",
    500 => "HTTP/1.1 500 Internal Server Error\r\n", 503 => "HTTP/1.1 503 Service Unavailable\r\n"
  }.freeze

  def self.hex_val(b)
    return b - 48 if b >= 48 && b <= 57
    return b - 55 if b >= 65 && b <= 70
    return b - 87 if b >= 97 && b <= 102
    -1
  end

  def self.unescape(str)
    return str if !str.include?("%") && !str.include?("+")
    out = +""
    i = 0
    len = str.bytesize
    while i < len
      b = str.getbyte(i)
      if b == 43
        out << " "; i += 1
      elsif b == 37 && i + 2 < len
        h1 = hex_val(str.getbyte(i + 1)); h2 = hex_val(str.getbyte(i + 2))
        if h1 >= 0 && h2 >= 0
          out << ((h1 << 4) | h2).chr; i += 3
        else
          out << "%"; i += 1
        end
      else
        out << b.chr; i += 1
      end
    end
    out
  end

  class Request
    attr_reader :method, :path, :query_string, :env

    def initialize
      @method = ""; @path = ""; @query_string = ""; @head = ""; @body = ""
      @body_loaded = true; @env = nil; @query = nil
    end

    def reset(method, path, query_string, head, body, env = nil, body_loaded = true)
      @method = method; @path = path; @query_string = query_string
      @head = head; @body = body; @body_loaded = body_loaded; @env = env; @query = nil
      self
    end

    def body
      unless @body_loaded
        @body_loaded = true
        if @env
          input = @env["rack.input"]
          if input
            data = input.read
            @body = data if data
          end
        end
      end
      @body
    end

    def query
      return @query if @query
      parsed = {}
      qs = @query_string
      unless qs.empty?
        pos = 0; qlen = qs.bytesize
        while pos <= qlen
          amp = qs.index("&", pos)
          pair_end = amp || qlen
          if pair_end > pos
            eq = qs.index("=", pos)
            if eq && eq < pair_end
              parsed[Road.unescape(qs[pos, eq - pos])] = Road.unescape(qs[eq + 1, pair_end - eq - 1])
            else
              parsed[Road.unescape(qs[pos, pair_end - pos])] = ""
            end
          end
          break if amp.nil?
          pos = amp + 1
        end
      end
      @query = parsed
    end

    def header(name)
      needle = name.downcase
      if @env
        return @env["CONTENT_TYPE"] if needle == "content-type"
        return @env["CONTENT_LENGTH"] if needle == "content-length"
        return @env["HTTP_" + needle.upcase.tr("-", "_")]
      end
      return nil if @head.empty?
      nlen = needle.bytesize; pos = 0; hlen = @head.bytesize
      while pos < hlen
        line_end = @head.index("\r\n", pos) || hlen
        colon = @head.index(":", pos)
        if colon && colon < line_end && (colon - pos) == nlen && @head[pos, nlen].downcase == needle
          vs = colon + 1
          while vs < line_end && (@head.getbyte(vs) == 32 || @head.getbyte(vs) == 9); vs += 1; end
          ve = line_end
          while ve > vs && (@head.getbyte(ve - 1) == 32 || @head.getbyte(ve - 1) == 9); ve -= 1; end
          return @head[vs, ve - vs]
        end
        pos = line_end + 2
      end
      nil
    end
  end

  class Response
    attr_accessor :status

    def initialize
      @status = 200; @content_type = ""; @body = ""; @buf = +""
      @body_owned = false; @has_headers = false; @has_content_length = false
      @header_keys = []; @header_vals = []
    end

    def reset
      @status = 200; @content_type = ""; @body = ""; @body_owned = false; @has_content_length = false
      if @has_headers
        @header_keys.clear; @header_vals.clear; @has_headers = false
      end
      self
    end

    def [](key)
      k = key.downcase
      return @content_type.empty? ? nil : @content_type if k == "content-type"
      return nil unless @has_headers
      i = 0; n = @header_keys.length
      while i < n
        return @header_vals[i] if @header_keys[i] == k
        i += 1
      end
      nil
    end

    def []=(key, val)
      k = key.downcase; v = val.to_s
      if k == "content-type"
        @content_type = v; return v
      end
      @has_content_length = true if k == "content-length"
      if @has_headers
        i = 0; n = @header_keys.length
        while i < n
          if @header_keys[i] == k
            @header_vals[i] = v; return v
          end
          i += 1
        end
      end
      @has_headers = true; @header_keys << k; @header_vals << v
      v
    end

    def text(str)
      @content_type = "text/plain"; @body = str; @body_owned = false; nil
    end

    def write(str)
      unless @body_owned
        @buf.clear
        @buf << @body unless @body.empty?
        @body = @buf; @body_owned = true
      end
      @buf << str; nil
    end

    def redirect(location, status = 302)
      @status = status; self["location"] = location; nil
    end

    def write_to(out)
      line = STATUS_LINES[@status]
      if line; out << line else out << "HTTP/1.1 " << @status.to_s << " Unknown\r\n" end
      out << "content-type: " << @content_type << "\r\n" unless @content_type.empty?
      if @has_headers
        i = 0; n = @header_keys.length
        while i < n
          out << @header_keys[i] << ": " << @header_vals[i] << "\r\n"
          i += 1
        end
      end
      if @status == 204 || @status == 205 || @status == 304
        out << "\r\n"
      elsif @has_content_length
        out << "\r\n" << @body
      else
        out << "content-length: " << @body.bytesize.to_s << "\r\n\r\n" << @body
      end
      out
    end

    def to_rack
      headers = {}
      headers["content-type"] = @content_type unless @content_type.empty?
      if @has_headers
        i = 0; n = @header_keys.length
        while i < n
          headers[@header_keys[i]] = @header_vals[i]; i += 1
        end
      end
      if @status == 204 || @status == 205 || @status == 304
        [@status, headers, []]
      else
        headers["content-length"] = @body.bytesize.to_s unless @has_content_length
        [@status, headers, @body.empty? ? [] : [@body]]
      end
    end
  end

  class Route
    attr_reader :method

    def initialize(method, pattern, block)
      @method = method
      @pattern = pattern.start_with?("/") ? pattern : "/" + pattern
      @kind = 0; @prefix = ""; @prefix_len = 0
      @segments = []; @is_param = []; @param_count = 0
      @block0 = nil; @block1 = nil; @block2 = nil; @block3 = nil

      if @pattern != "/"
        parts = @pattern[1, @pattern.bytesize - 1].split("/", -1)
        i = 0; n = parts.length
        while i < n
          seg = parts[i]
          if seg.start_with?(":") && seg.bytesize > 1
            @segments << ""; @is_param << 1; @param_count += 1
          else
            @segments << seg; @is_param << 0
          end
          i += 1
        end
        if @param_count == 1 && @is_param[n - 1] == 1
          @kind = 1
          @prefix = @pattern[0, @pattern.rindex("/") + 1]
          @prefix_len = @prefix.bytesize
        elsif @param_count > 0
          @kind = 2
        end
      end

      if @param_count == 0; @block0 = block
      elsif @param_count == 1; @block1 = block
      elsif @param_count == 2; @block2 = block
      elsif @param_count == 3; @block3 = block
      else raise ArgumentError, "Road supports at most 3 path params per route"
      end
    end

    def match_and_call(path, req, res)
      if @kind == 0
        return false unless path == @pattern
        @block0.call(req, res); return true
      end
      if @kind == 1
        plen = path.bytesize
        return false unless plen > @prefix_len && path.start_with?(@prefix) && path.index("/", @prefix_len).nil?
        @block1.call(req, res, path[@prefix_len, plen - @prefix_len]); return true
      end
      match_general(path, req, res, true)
    end

    def match_path?(path)
      return path == @pattern if @kind == 0
      if @kind == 1
        plen = path.bytesize
        return plen > @prefix_len && path.start_with?(@prefix) && path.index("/", @prefix_len).nil?
      end
      match_general(path, nil, nil, false)
    end

    private

    def match_general(path, req, res, invoke)
      return false unless path.start_with?("/")
      plen = path.bytesize; pos = 1; seg_count = @segments.length
      i = 0; cap = 0; p1 = ""; p2 = ""; p3 = ""
      while i < seg_count
        return false if pos > plen
        slash = path.index("/", pos)
        seg_end = slash || plen
        seg_len = seg_end - pos
        if @is_param[i] == 1
          return false if seg_len == 0
          if invoke
            val = path[pos, seg_len]
            if cap == 0; p1 = val elsif cap == 1; p2 = val else p3 = val end
            cap += 1
          end
        else
          expected = @segments[i]
          return false unless seg_len == expected.bytesize && path[pos, seg_len] == expected
        end
        i += 1
        if i < seg_count
          return false if slash.nil?
          pos = slash + 1
        else
          return false unless slash.nil?
        end
      end
      if invoke
        if @param_count == 1; @block1.call(req, res, p1)
        elsif @param_count == 2; @block2.call(req, res, p1, p2)
        else @block3.call(req, res, p1, p2, p3)
        end
      end
      true
    end
  end

  class Router
    def initialize
      @get_routes = []; @post_routes = []; @put_routes = []; @patch_routes = []
      @delete_routes = []; @head_routes = []; @options_routes = []; @all_routes = []
      @req = Request.new; @res = Response.new
    end

    def add(method, pattern, block)
      route = Route.new(method, pattern, block)
      list = routes_for(method)
      list << route if list
      @all_routes << route
      route
    end

    def serve(method, path, query, head, body, out)
      req = @req.reset(method, path, query, head, body)
      res = @res.reset
      dispatch(method, path, req, res)
      res.write_to(out)
    end

    def call(env)
      method = env["REQUEST_METHOD"] || "GET"
      path = env["PATH_INFO"] || "/"
      query = env["QUERY_STRING"] || ""
      req = Request.new.reset(method, path, query, "", "", env, false)
      res = Response.new
      dispatch(method, path, req, res)
      res.to_rack
    end

    private

    def routes_for(method)
      return @get_routes if method == "GET"
      return @post_routes if method == "POST"
      return @put_routes if method == "PUT"
      return @patch_routes if method == "PATCH"
      return @delete_routes if method == "DELETE"
      return @head_routes if method == "HEAD"
      return @options_routes if method == "OPTIONS"
      nil
    end

    def dispatch(method, path, req, res)
      routes = routes_for(method)
      if routes
        i = 0; n = routes.length
        while i < n
          return true if routes[i].match_and_call(path, req, res)
          i += 1
        end
      end
      allow = allowed_methods(path)
      if allow.empty?
        res.status = 404
      else
        res.status = 405
        res["allow"] = allow
      end
      false
    end

    def allowed_methods(path)
      out = +""
      i = 0; n = @all_routes.length
      while i < n
        route = @all_routes[i]
        if route.match_path?(path)
          m = route.method
          unless out.include?(m)
            out << ", " unless out.empty?
            out << m
          end
        end
        i += 1
      end
      out
    end
  end

  class << self
    def _router; @_router ||= Router.new; end
    def get(pattern, &block); _router.add("GET", pattern, block); end
    def post(pattern, &block); _router.add("POST", pattern, block); end
    def put(pattern, &block); _router.add("PUT", pattern, block); end
    def patch(pattern, &block); _router.add("PATCH", pattern, block); end
    def delete(pattern, &block); _router.add("DELETE", pattern, block); end
    def head(pattern, &block); _router.add("HEAD", pattern, block); end
    def options(pattern, &block); _router.add("OPTIONS", pattern, block); end
    def serve(method, path, query, head, body, out); _router.serve(method, path, query, head, body, out); end
    def call(env); _router.call(env); end
  end
end
