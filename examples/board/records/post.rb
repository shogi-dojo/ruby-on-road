require "json"

# A post row. Plain data with no persistence methods: repos/posts.rb builds these.
class Post
  attr_reader :id, :title, :body, :created_at

  def initialize(id, title, body, created_at)
    @id = id
    @title = title
    @body = body
    @created_at = created_at
  end

  def to_json_text
    JSON.generate({"id" => @id, "title" => @title, "body" => @body, "created_at" => @created_at})
  end
end
