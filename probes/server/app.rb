# Server under test for probes/server/check.rb: a Road app on Road::Server.
#
#   PORT=4600 IDLE_TIMEOUT=1 ruby probes/server/app.rb
#   $SPINEL_ROOT/bin/spinel --strict-require probes/server/app.rb -o build/server-app
require_relative "../../lib/road"
require_relative "../../lib/road/server"

class LimitsApp < Road
  get "/hello/:name" do |name|
    text "Hello, #{name}!"
  end

  post "/echo" do
    text "#{body.bytesize} bytes"
  end

  # A multipart upload: its byte sum read a chunk at a time, then saved under SAVE_DIR.
  post "/upload" do
    file = upload("file")
    halt 400, "no file" unless file
    spooled = !file.path.nil?
    held = file.path ? "" : file.data
    source = Road::Chunks.new(held, file.path)
    sum = 0
    while (chunk = source.read)
      chunk.each_byte { |b| sum = (sum + b) % 4294967296 }
    end
    saved = file.save_as("#{ENV.fetch("SAVE_DIR", "build")}/#{file.filename}")
    mode = format("%o", File.stat(saved).mode & 0o777)
    text "#{file.filename} #{file.size} bytes sum=#{sum} spooled=#{spooled} note=#{form["note"]} mode=#{mode}"
  end

  # Streams a saved file back from disk.
  get "/files/:name" do |name|
    send_file(ENV.fetch("SAVE_DIR", "build"), name, nil)
  end
end

Road::Server.from_env(LimitsApp.handler).run
