# frozen_string_literal: true

require_relative "../../lib/road"

class RoadHelloApp < Road
  get "/hello/:name" do |_req, res, name|
    res.text "Hello, #{name}!"
  end

  post "/echo" do |req, res|
    res.text req.body
  end
end

run RoadHelloApp
