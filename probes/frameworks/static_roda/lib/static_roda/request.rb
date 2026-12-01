# frozen_string_literal: true

class StaticRoda
  class Request
    attr_reader :scope, :captures, :remaining_path, :request_method, :path_info, :query_string

    # env is nil when a server hands the request fields over directly (StaticRoda.serve);
    # the Hash is then built only if something asks for it.
    def initialize(scope, env, request_method, path_info, query_string)
      @scope = scope
      @env = env
      @request_method = request_method
      @path_info = path_info
      @query_string = query_string
      @captures = []
      @remaining_path = path_info
    end

    def env
      @env ||= {"REQUEST_METHOD" => @request_method, "PATH_INFO" => @path_info,
                "SCRIPT_NAME" => "", "QUERY_STRING" => @query_string}
    end

    def real_remaining_path
      @remaining_path
    end

    def response
      @scope.response
    end

    def script_name
      env["SCRIPT_NAME"] || ""
    end

    def path
      "#{script_name}#{@path_info}"
    end

    def matched_path
      "#{script_name}#{@path_info.chomp(@remaining_path)}"
    end

    def http_version
      e = env
      e["SERVER_PROTOCOL"] || e["HTTP_VERSION"]
    end

    def is_get?
      @request_method == "GET"
    end

    def get?
      @request_method == "GET"
    end

    def post?
      @request_method == "POST"
    end

    def put?
      @request_method == "PUT"
    end

    def patch?
      @request_method == "PATCH"
    end

    def delete?
      @request_method == "DELETE"
    end

    def head?
      @request_method == "HEAD"
    end

    def options?
      @request_method == "OPTIONS"
    end

    def on(*args, &block)
      if args.empty?
        always(&block)
      else
        if_match(args, false, &block)
      end
    end

    def is(*args, &block)
      if args.empty?
        always(&block) if empty_path?
      else
        if_match(args, true, &block)
      end
    end

    def root(&block)
      always(&block) if @remaining_path == "/" && is_get?
    end

    def get(*args, &block)
      _verb(args, &block) if is_get?
    end

    def post(*args, &block)
      _verb(args, &block) if post?
    end

    def put(*args, &block)
      _verb(args, &block) if put?
    end

    def patch(*args, &block)
      _verb(args, &block) if patch?
    end

    def delete(*args, &block)
      _verb(args, &block) if delete?
    end

    def head(*args, &block)
      _verb(args, &block) if head?
    end

    def options(*args, &block)
      _verb(args, &block) if options?
    end

    def halt(res = nil)
      throw :halt, (res || response.finish)
    end

    def redirect(path = nil, status = nil)
      target = path.nil? ? default_redirect_path : path
      code = status.nil? ? default_redirect_status : status
      response.redirect(target, code)
      throw :halt, response.finish
    end

    def run(app)
      e = env
      rp = real_remaining_path
      script_name = e["SCRIPT_NAME"]
      path_info = e["PATH_INFO"]
      begin
        e["SCRIPT_NAME"] = "#{script_name}#{path_info.chomp(rp)}"
        e["PATH_INFO"] = rp
        throw :halt, app.call(e)
      ensure
        e["SCRIPT_NAME"] = script_name
        e["PATH_INFO"] = path_info
      end
    end

    def block_result(result)
      res = response
      if res.empty? && (body = block_result_body(result))
        res.write(body)
      end
    end

    def inspect
      "#<#{self.class} #{@request_method} #{path}>"
    end

    def _reset_remaining_path(path)
      @remaining_path = path
    end

    def _dispatch_verb(verb, args, blk)
      case verb
      when :root
        _always_proc(blk) if @remaining_path == "/" && is_get?
      when :on
        args.empty? ? _always_proc(blk) : _if_match_proc(args, false, blk)
      when :is
        if args.empty?
          _always_proc(blk) if empty_path?
        else
          _if_match_proc(args, true, blk)
        end
      when :get     then _verb_proc(args, blk) if is_get?
      when :post    then _verb_proc(args, blk) if post?
      when :put     then _verb_proc(args, blk) if put?
      when :patch   then _verb_proc(args, blk) if patch?
      when :delete  then _verb_proc(args, blk) if delete?
      when :head    then _verb_proc(args, blk) if head?
      when :options then _verb_proc(args, blk) if options?
      end
    end

    private

    def _verb(args, &block)
      if args.empty?
        always(&block)
      else
        if_match(args, true, &block)
      end
    end

    def _verb_proc(args, blk)
      if args.empty?
        _always_proc(blk)
      else
        _if_match_proc(args, true, blk)
      end
    end

    def always
      block_result(yield)
      throw :halt, response.finish
    end

    def _always_proc(blk)
      block_result(blk.call)
      throw :halt, response.finish
    end

    def empty_path?
      @remaining_path.empty?
    end

    def default_redirect_path
      raise StaticRoda::Error, "must provide path argument to redirect for get requests" if is_get?
      p = path
      p.start_with?("//") ? "/" : p
    end

    def default_redirect_status
      302
    end

    def block_result_body(result)
      case result
      when String
        result
      when nil, false
        nil
      else
        unsupported_block_result(result)
      end
    end

    def if_match(args, terminal = false)
      path = @remaining_path
      captures = @captures
      captures.clear

      if match_all(args) && (!terminal || empty_path?)
        val = case captures.length
              when 0 then yield
              when 1 then yield(captures[0])
              when 2 then yield(captures[0], captures[1])
              else yield(*captures)
              end
        block_result(val)
        throw :halt, response.finish
      else
        @remaining_path = path
        false
      end
    end

    def _if_match_proc(args, terminal, blk)
      path = @remaining_path
      captures = @captures
      captures.clear

      if match_all(args) && (!terminal || empty_path?)
        val = case captures.length
              when 0 then blk.call
              when 1 then blk.call(captures[0])
              when 2 then blk.call(captures[0], captures[1])
              else blk.call(*captures)
              end
        block_result(val)
        throw :halt, response.finish
      else
        @remaining_path = path
        false
      end
    end

    def match_all(args)
      i = 0
      len = args.length
      while i < len
        return false unless match(args[i])
        i += 1
      end
      true
    end

    def match(matcher)
      if matcher.is_a?(String)
        _match_string(matcher)
      elsif matcher.equal?(String)
        _match_segment
      elsif matcher.equal?(Integer)
        _match_integer
      elsif matcher.is_a?(Symbol)
        _match_segment
      elsif matcher.equal?(true)
        true
      elsif matcher.nil? || matcher.equal?(false)
        false
      elsif matcher.is_a?(Array)
        _match_array(matcher)
      elsif matcher.is_a?(Hash)
        _match_hash(matcher)
      elsif matcher.is_a?(Proc)
        matcher.call
      else
        unsupported_matcher(matcher)
      end
    end

    def _match_string(str)
      rp = @remaining_path
      return false unless rp.getbyte(0) == 47

      bsize = str.bytesize
      if bsize == 0
        nb = rp.getbyte(1)
        if nb.nil?
          @remaining_path = ""
          return true
        elsif nb == 47
          @remaining_path = rp.byteslice(1, rp.bytesize - 1)
          return true
        else
          return false
        end
      end

      after = bsize + 1
      rp_bsize = rp.bytesize
      return false if rp_bsize < after

      if rp_bsize == after
        return false unless rp.end_with?(str)
        @remaining_path = ""
        true
      elsif rp.getbyte(after) == 47
        return false unless rp.rindex(str, 1) == 1
        @remaining_path = rp.byteslice(after, rp_bsize - after)
        true
      else
        false
      end
    end

    def _match_segment
      rp = @remaining_path
      return false unless rp.getbyte(0) == 47

      if (last = rp.index("/", 1))
        return false if last == 1
        @captures << rp[1, last - 1]
        @remaining_path = rp[last, rp.length - last]
        true
      elsif rp.length > 1
        @captures << rp[1, rp.length - 1]
        @remaining_path = ""
        true
      else
        false
      end
    end

    def _match_integer
      rp = @remaining_path
      return false unless rp.getbyte(0) == 47

      bsize = rp.bytesize
      i = 1
      while i < bsize
        b = rp.getbyte(i)
        break if b == 47
        return false if b < 48 || b > 57
        i += 1
      end

      seg_len = i - 1
      return false if seg_len == 0 || seg_len > 100

      @captures << rp.byteslice(1, seg_len).to_i
      @remaining_path = i < bsize ? rp.byteslice(i, bsize - i) : ""
      true
    end

    def _match_array(matcher)
      i = 0
      len = matcher.length
      while i < len
        m = matcher[i]
        if match(m)
          @captures << m if m.is_a?(String)
          return true
        end
        i += 1
      end
      false
    end

    def _match_hash(hash)
      rp = @remaining_path
      captures_len = @captures.length

      hash.each do |k, v|
        unless _match_hash_key(k, v)
          @remaining_path = rp
          @captures.slice!(captures_len, @captures.length - captures_len)
          return false
        end
      end
      true
    end

    def _match_hash_key(key, val)
      case key
      when :method
        _match_method(val)
      else
        unsupported_matcher(key)
      end
    end

    def _match_method(type)
      if type.is_a?(Array)
        i = 0
        len = type.length
        while i < len
          return true if _match_method(type[i])
          i += 1
        end
        false
      else
        type.to_s.upcase == @request_method
      end
    end

    def unsupported_block_result(result)
      raise StaticRoda::Error, "unsupported block result: #{result.inspect}"
    end

    def unsupported_matcher(matcher)
      raise StaticRoda::Error, "unsupported matcher: #{matcher.inspect}"
    end
  end
end
