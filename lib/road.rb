# frozen_string_literal: true

# Road: a typed-core web framework for CRuby and Spinel native compilation.
# Routes are compiled into a static-first segment tree with :param and *splat
# support, zero-scan 404/405 resolution, and a thin Road.call(env) Rack adapter.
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

  # Decodes "+" and "%XX" (form and query encoding). Copies untouched byte runs whole
  # and returns a UTF-8 string, so percent-encoded multibyte characters survive.
  def self.unescape(str)
    return str if !str.include?("%") && !str.include?("+")
    out = "".b
    i = 0
    run = 0
    len = str.bytesize
    while i < len
      b = str.getbyte(i)
      if b == 43
        out << str.byteslice(run, i - run) if i > run
        out << " "; i += 1; run = i
      elsif b == 37 && i + 2 < len
        h1 = hex_val(str.getbyte(i + 1)); h2 = hex_val(str.getbyte(i + 2))
        if h1 >= 0 && h2 >= 0
          out << str.byteslice(run, i - run) if i > run
          out << ((h1 << 4) | h2).chr; i += 3; run = i
        else
          i += 1
        end
      else
        i += 1
      end
    end
    out << str.byteslice(run, len - run) if len > run
    out.force_encoding("UTF-8")
  end

  # Parses "a=1&b=two+words" (query strings and urlencoded form bodies) into a Hash of
  # unescaped Strings. A key without "=" maps to "". Later duplicates win.
  def self.parse_pairs(qs)
    parsed = {}
    return parsed if qs.empty?
    pos = 0; qlen = qs.bytesize
    while pos <= qlen
      amp = qs.index("&", pos)
      pair_end = amp || qlen
      if pair_end > pos
        eq = qs.index("=", pos)
        if eq && eq < pair_end
          parsed[unescape(qs[pos, eq - pos])] = unescape(qs[eq + 1, pair_end - eq - 1])
        else
          parsed[unescape(qs[pos, pair_end - pos])] = ""
        end
      end
      break if amp.nil?
      pos = amp + 1
    end
    parsed
  end

  # Escapes & < > " ' for HTML text and attribute values. Returns str itself when
  # nothing needs escaping, so the common case allocates nothing.
  def self.h(str)
    s = str.to_s
    return s unless s.include?("&") || s.include?("<") || s.include?(">") || s.include?("\"") || s.include?("'")
    out = +""
    i = 0
    run = 0
    len = s.bytesize
    while i < len
      b = s.getbyte(i)
      rep = nil
      if b == 38 then rep = "&amp;"
      elsif b == 60 then rep = "&lt;"
      elsif b == 62 then rep = "&gt;"
      elsif b == 34 then rep = "&quot;"
      elsif b == 39 then rep = "&#39;"
      end
      if rep
        out << s.byteslice(run, i - run) if i > run
        out << rep
        run = i + 1
      end
      i += 1
    end
    out << s.byteslice(run, len - run) if len > run
    out
  end

  def self.seg_match?(path, pos, len, key)
    return false unless key.bytesize == len
    i = 0
    while i < len
      return false unless path.getbyte(pos + i) == key.getbyte(i)
      i += 1
    end
    true
  end

  class Request
    attr_reader :method, :path, :query_string, :env, :params

    def initialize
      @method = ""; @path = ""; @query_string = ""; @head = ""; @body = ""
      @body_loaded = true; @env = nil; @query = nil; @form = nil
      @params = []; @param_names = nil
    end

    def reset(method, path, query_string, head, body, env = nil, body_loaded = true)
      @method = method; @path = path; @query_string = query_string
      @head = head; @body = body; @body_loaded = body_loaded; @env = env; @query = nil; @form = nil
      @params.clear unless @params.empty?
      @param_names = nil
      self
    end

    def _set_param_names(names)
      @param_names = names
    end

    def param(name)
      names = @param_names
      return nil if names.nil?
      i = 0; n = names.length
      while i < n
        return @params[i] if names[i] == name
        i += 1
      end
      nil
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
      @query = Road.parse_pairs(@query_string)
    end

    # The urlencoded body as a Hash of Strings (application/x-www-form-urlencoded).
    def form
      return @form if @form
      raw = body
      raw = raw.dup.force_encoding("UTF-8") unless raw.encoding == Encoding::UTF_8
      @form = Road.parse_pairs(raw)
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

    def html(str)
      @content_type = "text/html; charset=utf-8"; @body = str; @body_owned = false; nil
    end

    # str is already-encoded JSON.
    def json(str)
      @content_type = "application/json"; @body = str; @body_owned = false; nil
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
    attr_reader :method, :param_names

    def initialize(method, param_names, block)
      @method = method
      @param_names = param_names
      @param_count = param_names.length
      @block0 = nil; @block1 = nil; @block2 = nil; @block3 = nil
      if @param_count == 0 || @param_count > 3
        @block0 = block
      elsif @param_count == 1
        @block1 = block
      elsif @param_count == 2
        @block2 = block
      else
        @block3 = block
      end
    end

    def invoke(req, res, params)
      req._set_param_names(@param_names)
      if @param_count == 0 || @param_count > 3
        @block0.call(req, res)
      elsif @param_count == 1
        @block1.call(req, res, params[0])
      elsif @param_count == 2
        @block2.call(req, res, params[0], params[1])
      else
        @block3.call(req, res, params[0], params[1], params[2])
      end
    end
  end

  class Node
    # Static child fan-out threshold: <= HASH_THRESHOLD scans a compact Array
    # with zero-allocation byte comparison; > HASH_THRESHOLD promotes to a Hash
    # for O(1) lookup on wide nodes (e.g. /api/v1/res0..res166).
    HASH_THRESHOLD = 8

    attr_reader :param_child, :splat_child, :allow

    def initialize
      @child_keys = []
      @child_nodes = []
      @child_hash = nil
      @child_count = 0
      @param_child = nil
      @splat_child = nil
      @get_route = nil
      @post_route = nil
      @put_route = nil
      @patch_route = nil
      @delete_route = nil
      @head_route = nil
      @options_route = nil
      @has_routes = false
      @allow = ""
    end

    def has_routes?
      @has_routes
    end

    def child_or_add_static(seg)
      if @child_hash
        existing = @child_hash[seg]
        return existing if existing
        node = Node.new
        @child_hash[seg] = node
        @child_count += 1
        return node
      end
      i = 0
      while i < @child_count
        return @child_nodes[i] if @child_keys[i] == seg
        i += 1
      end
      node = Node.new
      @child_keys << seg
      @child_nodes << node
      @child_count += 1
      if @child_count > HASH_THRESHOLD
        h = {}
        j = 0
        while j < @child_count
          h[@child_keys[j]] = @child_nodes[j]
          j += 1
        end
        @child_hash = h
        @child_keys.clear
        @child_nodes.clear
      end
      node
    end

    def param_child_or_add
      @param_child ||= Node.new
    end

    def splat_child_or_add
      @splat_child ||= Node.new
    end

    def find_static(path, pos, len)
      return nil if @child_count == 0
      if @child_hash
        return @child_hash[path[pos, len]]
      end
      i = 0
      while i < @child_count
        return @child_nodes[i] if Road.seg_match?(path, pos, len, @child_keys[i])
        i += 1
      end
      nil
    end

    def set_route(method, route)
      if method == "GET"; @get_route = route
      elsif method == "POST"; @post_route = route
      elsif method == "PUT"; @put_route = route
      elsif method == "PATCH"; @patch_route = route
      elsif method == "DELETE"; @delete_route = route
      elsif method == "HEAD"; @head_route = route
      elsif method == "OPTIONS"; @options_route = route
      else return
      end
      @has_routes = true
      unless @allow.include?(method)
        @allow = @allow.empty? ? method : (@allow + ", " + method)
      end
    end

    def route_for(method)
      return @get_route if method == "GET"
      return @post_route if method == "POST"
      return @put_route if method == "PUT"
      return @patch_route if method == "PATCH"
      return @delete_route if method == "DELETE"
      return @head_route if method == "HEAD"
      return @options_route if method == "OPTIONS"
      nil
    end
  end

  class Router
    def initialize
      @root = Node.new
      @req = Request.new
      @res = Response.new
    end

    def add(method, pattern, block)
      pat = pattern.start_with?("/") ? pattern : "/" + pattern
      node = @root
      param_names = []

      if pat != "/"
        parts = pat[1, pat.bytesize - 1].split("/", -1)
        i = 0; n = parts.length
        while i < n
          seg = parts[i]
          if seg.start_with?(":") && seg.bytesize > 1
            param_names << seg[1, seg.bytesize - 1]
            node = node.param_child_or_add
          elsif seg.start_with?("*") && seg.bytesize > 1
            raise ArgumentError, "*splat segment must be trailing" unless i == n - 1
            param_names << seg[1, seg.bytesize - 1]
            node = node.splat_child_or_add
          else
            node = node.child_or_add_static(seg)
          end
          i += 1
        end
      end

      route = Route.new(method, param_names, block)
      node.set_route(method, route)
      route
    end

    def serve(method, path, query, head, body, out)
      req = @req.reset(method, path, query, head, body)
      res = @res.reset
      dispatch(method, path, req, res)
      res.write_to(out)
    end

    # Road::Server handler interface: one parsed request line, response appended to out.
    def respond(method, target, head, body, out)
      q = target.index("?")
      return serve(method, target, "", head, body, out) if q.nil?
      serve(method, target[0, q], target[q + 1, target.length - q - 1], head, body, out)
    end

    # Road reads request headers from head, so the server slices it for every request.
    def needs_head
      true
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

    def dispatch(method, path, req, res)
      params = req.params
      node = walk(path, params)
      if node.nil?
        res.status = 404
        return false
      end
      route = node.route_for(method)
      if route.nil?
        res.status = 405
        res["allow"] = node.allow
        return false
      end
      route.invoke(req, res, params)
      true
    end

    def walk(path, params)
      plen = path.bytesize
      return nil if plen == 0 || path.getbyte(0) != 47
      if plen == 1
        return @root if @root.has_routes?
        sp = @root.splat_child
        if sp && sp.has_routes?
          params << ""
          return sp
        end
        return nil
      end

      node = @root
      pos = 1
      while true
        slash = path.index("/", pos)
        seg_end = slash || plen
        seg_len = seg_end - pos

        sc = node.find_static(path, pos, seg_len)
        pc = node.param_child
        sp = node.splat_child

        if sc
          return walk_backtrack(node, path, pos, plen, params) if pc || sp
          node = sc
          if slash.nil?
            return node.has_routes? ? node : nil
          end
          pos = slash + 1
        elsif pc && seg_len > 0
          return walk_backtrack(node, path, pos, plen, params) if sp
          params << path[pos, seg_len]
          node = pc
          if slash.nil?
            return node.has_routes? ? node : nil
          end
          pos = slash + 1
        elsif sp && sp.has_routes?
          params << path[pos, plen - pos]
          return sp
        else
          return nil
        end
      end
    end

    def walk_backtrack(node, path, pos, plen, params)
      slash = path.index("/", pos)
      seg_end = slash || plen
      seg_len = seg_end - pos
      saved = params.length

      sc = node.find_static(path, pos, seg_len)
      if sc
        if slash.nil?
          return sc if sc.has_routes?
        else
          res = walk_backtrack(sc, path, slash + 1, plen, params)
          return res if res
        end
        while params.length > saved; params.pop; end
      end

      pc = node.param_child
      if pc && seg_len > 0
        params << path[pos, seg_len]
        if slash.nil?
          return pc if pc.has_routes?
        else
          res = walk_backtrack(pc, path, slash + 1, plen, params)
          return res if res
        end
        while params.length > saved; params.pop; end
      end

      sp = node.splat_child
      if sp && sp.has_routes?
        params << path[pos, plen - pos]
        return sp
      end

      nil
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
    # The object Road::Server dispatches to (see lib/road/server.rb).
    def handler; _router; end
  end
end
