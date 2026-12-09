# Helpers the board's templates call (views/*.erb, compiled into views.rb by
# bin/road-views); they share the generated Views module.
module Views
  STYLE = "body{font:16px/1.5 system-ui,sans-serif;max-width:42rem;margin:2rem auto;padding:0 1rem}" \
          "article{border-bottom:1px solid #ddd;padding:.5rem 0}input,textarea{width:100%;font:inherit}" \
          ".error{color:#b00020}small{color:#666}"

  def self.time(seconds)
    Time.at(seconds).utc.strftime("%Y-%m-%d %H:%M UTC")
  end
end
