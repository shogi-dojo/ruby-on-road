# Hanami's HTTP layer: hanami-router with Hanami::Action classes (a full Hanami app
# adds its own middleware on top).
require "hanami/router"
require "hanami/action"
require_relative "items"

module HanamiBench
  class Up < Hanami::Action
    def handle(_req, res)
      res.format = :json
      res.body = BenchItems::UP
    end
  end

  class Show < Hanami::Action
    def handle(req, res)
      res.format = :json
      body = BenchItems.find_json(req.params[:id].to_i)
      res.status = 404 unless body
      res.body = body || ""
    end
  end
end

run(Hanami::Router.new do
  get "/up", to: HanamiBench::Up.new
  get "/items/:id", to: HanamiBench::Show.new
end)
