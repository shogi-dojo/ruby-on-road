# HTML for posts, as plain methods. Every interpolated value goes through Road.h.
module Views
  STYLE = "body{font:16px/1.5 system-ui,sans-serif;max-width:42rem;margin:2rem auto;padding:0 1rem}" \
          "article{border-bottom:1px solid #ddd;padding:.5rem 0}input,textarea{width:100%;font:inherit}" \
          ".error{color:#b00020}small{color:#666}"

  def self.layout(title, content)
    out = +"<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\">"
    out << "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
    out << "<title>" << Road.h(title) << "</title><style>" << STYLE << "</style></head><body>"
    out << "<header><a href=\"/\">Board</a></header><main>" << content << "</main></body></html>"
    out
  end

  def self.time(seconds)
    Time.at(seconds).utc.strftime("%Y-%m-%d %H:%M UTC")
  end

  def self.index(posts, error, title, body)
    out = +"<h1>Board</h1>"
    out << "<form method=\"post\" action=\"/posts\">"
    out << "<p class=\"error\">" << Road.h(error) << "</p>" unless error.empty?
    out << "<p><input name=\"title\" placeholder=\"Title\" value=\"" << Road.h(title) << "\"></p>"
    out << "<p><textarea name=\"body\" rows=\"3\" placeholder=\"Say something\">" << Road.h(body) << "</textarea></p>"
    out << "<p><button>Post</button></p></form>"
    posts.each do |post|
      out << "<article><h2><a href=\"/posts/" << post.id.to_s << "\">" << Road.h(post.title) << "</a></h2>"
      out << "<small>" << time(post.created_at) << "</small></article>"
    end
    layout("Board", out)
  end

  def self.show(post)
    out = +"<article><h1>" << Road.h(post.title) << "</h1>"
    out << "<small>" << time(post.created_at) << "</small>"
    out << "<p>" << Road.h(post.body) << "</p></article>"
    layout(post.title, out)
  end

  def self.not_found
    layout("Not found", "<h1>Not found</h1>")
  end
end
