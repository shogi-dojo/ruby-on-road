# frozen_string_literal: true

class StaticRoda
  module Plugins
    module DefaultHeaders
      module ClassMethods
        def default_headers(headers = nil)
          if headers
            base = @default_headers || StaticRoda::Response::DEFAULT_HEADERS
            @default_headers = base.merge(headers).freeze
          else
            @default_headers || StaticRoda::Response::DEFAULT_HEADERS
          end
        end
      end

      module InstanceMethods
        private

        def _create_response
          StaticRoda::Response.new(self, self.class.default_headers)
        end
      end

      module ResponseMethods
        def default_headers
          @scope.class.default_headers
        end
      end
    end
  end
end
