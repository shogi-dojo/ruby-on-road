# frozen_string_literal: true

require_relative "static_roda/response"
require_relative "static_roda/request"

class StaticRoda
  class Error < StandardError; end

  class RouteBox
    attr_reader :block

    def initialize(block)
      @block = block
    end

    def dispatch(r)
      @block.call(r)
    end
  end

  module Plugins; end

  class << self
    def route(&block)
      @route_box = RouteBox.new(block)
    end

    def route_block
      @route_box ? @route_box.block : nil
    end

    def route_box
      @route_box
    end

    def app
      self
    end

    def call(env)
      self.new(env, env["REQUEST_METHOD"] || "GET", env["PATH_INFO"] || "", env["QUERY_STRING"] || "")._call(@route_box)
    end

    # Server entry point: routes one request given as plain fields, with no env Hash,
    # and appends the HTTP/1.1 response to out.
    def serve(request_method, path_info, query_string, out)
      status, headers, body = self.new(nil, request_method, path_info, query_string)._call(@route_box)
      StaticRoda.write_http(out, status, headers, body)
    end

    def write_http(out, status, headers, body)
      line = STATUS_LINES[status]
      if line
        out << line
      else
        out << "HTTP/1.1 " << status.to_s << " Unknown\r\n"
      end
      headers.each { |k, v| out << k << ": " << v << "\r\n" }
      out << "\r\n"
      body.each { |part| out << part }
      out
    end
  end

  STATUS_LINES = {
    200 => "HTTP/1.1 200 OK\r\n", 201 => "HTTP/1.1 201 Created\r\n", 204 => "HTTP/1.1 204 No Content\r\n",
    301 => "HTTP/1.1 301 Moved Permanently\r\n", 302 => "HTTP/1.1 302 Found\r\n",
    303 => "HTTP/1.1 303 See Other\r\n", 304 => "HTTP/1.1 304 Not Modified\r\n",
    307 => "HTTP/1.1 307 Temporary Redirect\r\n", 308 => "HTTP/1.1 308 Permanent Redirect\r\n",
    400 => "HTTP/1.1 400 Bad Request\r\n", 401 => "HTTP/1.1 401 Unauthorized\r\n",
    403 => "HTTP/1.1 403 Forbidden\r\n", 404 => "HTTP/1.1 404 Not Found\r\n",
    405 => "HTTP/1.1 405 Method Not Allowed\r\n", 422 => "HTTP/1.1 422 Unprocessable Content\r\n",
    500 => "HTTP/1.1 500 Internal Server Error\r\n", 503 => "HTTP/1.1 503 Service Unavailable\r\n"
  }.freeze

  def initialize(env, request_method, path_info, query_string)
    @_request = _create_request(env, request_method, path_info, query_string)
    @_response = _create_response
  end

  def request
    @_request
  end

  def response
    @_response
  end

  def env
    @_request.env
  end

  def _call(box = self.class.route_box)
    r = @_request
    res = catch(:halt) do
      if box
        box.dispatch(r)
      else
        route(r)
      end
      @_response.finish
    end
    _after_route(res)
  end

  private

  def _create_request(env, request_method, path_info, query_string)
    Request.new(self, env, request_method, path_info, query_string)
  end

  def _create_response
    Response.new(self)
  end

  def route(_r)
    nil
  end

  def _after_route(res)
    res
  end
end
