# APP=roda|cuba|rack|roda-class-level bundle exec iodine ... probes/bench/config.ru
require_relative "apps"
run APPS.fetch(ENV.fetch("APP"))
