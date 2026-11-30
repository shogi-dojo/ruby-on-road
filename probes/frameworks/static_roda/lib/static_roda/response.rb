# frozen_string_literal: true

class StaticRoda
  module ResponseHeaders
    CONTENT_TYPE = "content-type"
    CONTENT_LENGTH = "content-length"
    LOCATION = "location"
  end

  class Response
    DEFAULT_HEADERS = { ResponseHeaders::CONTENT_TYPE => "text/html" }.freeze

    attr_reader :body, :headers
    attr_accessor :status

    def initialize(scope = nil, default_headers = nil)
      @scope = scope
      @default_headers = default_headers
      @headers = {}
      @body = []
      @length = 0
      @status = nil
    end

    def [](key)
      @headers[key]
    end

    def []=(key, value)
      @headers[key] = value
    end

    def default_headers
      @default_headers || DEFAULT_HEADERS
    end

    def default_status
      200
    end

    def empty?
      @body.empty?
    end

    def write(str)
      s = str.to_s
      @length += s.bytesize
      @body << s
      nil
    end

    def redirect(path, status = 302)
      @headers[ResponseHeaders::LOCATION] = path
      @status = status
      nil
    end

    def finish
      b = @body
      set_default_headers
      h = @headers

      if b.empty?
        s = @status || 404
        if s == 304 || s == 204 || (s >= 100 && s <= 199)
          h.delete(ResponseHeaders::CONTENT_TYPE)
        elsif s == 205
          h.delete(ResponseHeaders::CONTENT_TYPE)
          h[ResponseHeaders::CONTENT_LENGTH] = "0"
        else
          h[ResponseHeaders::CONTENT_LENGTH] ||= "0"
        end
      else
        s = @status || default_status
        h[ResponseHeaders::CONTENT_LENGTH] ||= @length.to_s
      end

      [s, h, b]
    end

    def finish_with_body(body)
      set_default_headers
      [@status || default_status, @headers, body]
    end

    def reset
      @headers = {}
      @body = []
      @length = 0
      @status = nil
      self
    end

    def inspect
      "#<#{self.class} #{@status.inspect} #{@headers.inspect} #{@body.inspect}>"
    end

    private

    def set_default_headers
      h = @headers
      default_headers.each do |k, v|
        h[k] ||= v
      end
    end
  end
end
