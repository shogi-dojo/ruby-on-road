require_relative "app"
require_relative "../../../lib/road/server"
Road::Server.from_env(ItemsApp.handler).run
