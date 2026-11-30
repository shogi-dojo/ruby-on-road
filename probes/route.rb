require_relative "app/app"
puts RoadApp.call({"REQUEST_METHOD"=>"GET", "PATH_INFO"=>"/", "SCRIPT_NAME"=>""})[2].join
