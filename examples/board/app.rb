# Board: the server PoC app (docs/server-poc.md). Boot and routes; every require is literal.
require_relative "../../lib/road"
require_relative "repos/posts"
require_relative "views/posts"

class Board < Road
  POSTS = Posts.new
  LATEST = 20

  get "/health" do |_req, res|
    res.text "ok"
  end

  get "/" do |_req, res|
    res.html Views.index(POSTS.latest(LATEST), "", "", "")
  end

  get "/posts/:id" do |_req, res, id|
    post = POSTS.find(id.to_i)
    if post
      res.html Views.show(post)
    else
      res.status = 404
      res.html Views.not_found
    end
  end

  get "/api/posts/:id" do |_req, res, id|
    post = POSTS.find(id.to_i)
    if post
      res.json post.to_json_text
    else
      res.status = 404
      res.json "{\"error\":\"not found\"}"
    end
  end

  post "/posts" do |req, res|
    form = req.form
    title = (form["title"] || "").strip
    body = (form["body"] || "").strip
    if title.empty? || body.empty?
      res.status = 422
      res.html Views.index(POSTS.latest(LATEST), "Title and body are required.", title, body)
    else
      id = POSTS.create(title, body)
      res.redirect "/posts/#{id}", 303
    end
  end
end
