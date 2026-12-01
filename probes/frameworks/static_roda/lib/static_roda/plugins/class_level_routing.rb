# frozen_string_literal: true

class StaticRoda
  module Plugins
    module ClassLevelRouting
      class RouteEntry
        attr_reader :verb, :args, :block

        def initialize(verb, args, block)
          @verb = verb
          @args = args
          @block = block
        end
      end

      module ClassMethods
        def class_level_routes
          @class_level_routes ||= []
        end

        def root(&block)
          class_level_routes << RouteEntry.new(:root, [], block)
        end

        def on(*args, &block)
          class_level_routes << RouteEntry.new(:on, args, block)
        end

        def is(*args, &block)
          class_level_routes << RouteEntry.new(:is, args, block)
        end

        def get(*args, &block)
          class_level_routes << RouteEntry.new(:get, args, block)
        end

        def post(*args, &block)
          class_level_routes << RouteEntry.new(:post, args, block)
        end

        def put(*args, &block)
          class_level_routes << RouteEntry.new(:put, args, block)
        end

        def patch(*args, &block)
          class_level_routes << RouteEntry.new(:patch, args, block)
        end

        def delete(*args, &block)
          class_level_routes << RouteEntry.new(:delete, args, block)
        end

        def head(*args, &block)
          class_level_routes << RouteEntry.new(:head, args, block)
        end

        def options(*args, &block)
          class_level_routes << RouteEntry.new(:options, args, block)
        end
      end

      module InstanceMethods
        def initialize(env, request_method, path_info, query_string)
          super
          @_original_remaining_path = @_request.remaining_path
        end

        private

        def _after_route(res)
          if res && res[0] == 404 && res[2].is_a?(Array) && res[2].empty?
            routes = self.class.class_level_routes
            unless routes.empty?
              @_response.reset
              r = @_request
              orig_path = @_original_remaining_path
              return catch(:halt) do
                i = 0
                len = routes.length
                while i < len
                  entry = routes[i]
                  r._reset_remaining_path(orig_path)
                  r._dispatch_verb(entry.verb, entry.args, entry.block)
                  i += 1
                end
                @_response.finish
              end
            end
          end
          res
        end
      end
    end
  end
end
