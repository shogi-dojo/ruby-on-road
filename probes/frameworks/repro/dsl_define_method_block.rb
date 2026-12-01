# Class-level DSL that define_method's a literal block (Roda route / Sinatra get shape)
class App
  def self.route(&blk) = define_method(:_route, &blk)
  def on(seg) = (yield if @path == seg)
  def call(path)
    @path = path; @out = "404"; _route; @out
  end
  def say(s) = @out = s
end
class Hello < App
  route { on("hello") { say "Hello!" } }
end
puts Hello.new.call("hello"), Hello.new.call("x")
