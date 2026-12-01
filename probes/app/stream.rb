module Stream
  def self.on_http(event)
    event.write_header("content-type", "text/plain")
    event.write("first\n")
    event.finish("second\n")
  end
end
