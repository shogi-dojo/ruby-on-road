require_relative "app/boot"
puts RoadApp.call({"REQUEST_METHOD"=>"GET", "PATH_INFO"=>"/answer", "SCRIPT_NAME"=>""})[2].join
