require "roda"
require_relative "routes/answers"

class RoadApp < Roda
  include Answers

  route do |r|
    response["content-type"] = "text/plain"
    r.root { "ok" }
    r.get("answer") { answer_text }
    r.post("echo") { r.body.read }
  end
end
