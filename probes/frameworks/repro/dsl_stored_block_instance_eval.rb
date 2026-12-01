# Stored block, instance_eval later (Cuba/Syro shape)
class App
  def initialize(&blk) = @blk = blk
  def on(seg) = (yield if @path == seg)
  def call(path)
    @path = path
    @out = "404"
    instance_eval(&@blk)
    @out
  end
  def say(s) = @out = s
end
APP = App.new { on("hello") { say "Hello!" } }
puts APP.call("hello"), APP.call("x")
