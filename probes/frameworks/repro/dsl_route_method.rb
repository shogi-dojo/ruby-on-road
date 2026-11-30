# Same DSL, but the route is a method the class defines from a literal block (static shape)
class App
  def on(seg) = (yield if @path == seg)
  def call(path)
    @path = path
    @out = "404"
    route
    @out
  end
  def say(s) = @out = s
end
class Hello < App
  def route
    on("hello") { say "Hello!" }
  end
end
APP = Hello.new
puts APP.call("hello"), APP.call("x")
