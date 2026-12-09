# Board: the server PoC app (docs/server-poc.md). Boot and routes; every require is literal.
require_relative "../../lib/road"
require_relative "repos/posts"
require_relative "views/posts"

class Board < Road
  POSTS = Posts.new
  LATEST = 20

  get "/health" do
    text "ok"
  end

  get "/" do
    html Views.index(POSTS.latest(LATEST), "", "", "")
  end

  get "/posts/:id" do |id|
    post = POSTS.find(id.to_i)
    if post
      html Views.show(post)
    else
      status 404
      html Views.not_found
    end
  end

  get "/api/posts/:id" do |id|
    post = POSTS.find(id.to_i)
    if post
      json post.to_json_text
    else
      status 404
      json "{\"error\":\"not found\"}"
    end
  end

  post "/posts" do
    title = (form["title"] || "").strip
    content = (form["body"] || "").strip
    if title.empty? || content.empty?
      status 422
      html Views.index(POSTS.latest(LATEST), "Title and body are required.", title, content)
    else
      id = POSTS.create(title, content)
      res.redirect "/posts/#{id}", 303
    end
  end
end
