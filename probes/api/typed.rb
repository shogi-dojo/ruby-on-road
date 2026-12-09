# Typed path segments: :name(int) matches 1 to 18 digits and passes an Integer.
require_relative "../../lib/road"
require_relative "support"

class TypedApp < Road
  get "/items/:id(int)" do |id|
    text "item #{id + 1} (#{id.class}) params=#{params["id"]}"
  end

  get "/items/new" do
    text "new item form"
  end

  get "/items/:slug" do |slug|
    text "item by slug #{slug}"
  end

  get "/users/:id(int)/posts/:n(int)" do |id, n|
    text "user #{id} post #{n} sum #{id + n}"
  end

  on "/orders/:id(int)" do
    before do
      set_header "x-trace", "order"
    end

    get do |id|
      text "order #{id * 2}"
    end
  end

  get "/only/:id(int)" do |id|
    text "only #{id}"
  end
end

show TypedApp, "int", "GET", "/items/41"
show TypedApp, "leading zeros", "GET", "/items/007"
show TypedApp, "static wins over int", "GET", "/items/new"
show TypedApp, "not digits falls to :slug", "GET", "/items/abc"
show TypedApp, "negative falls to :slug", "GET", "/items/-3"
show TypedApp, "19 digits falls to :slug", "GET", "/items/1234567890123456789"
show TypedApp, "18 digits", "GET", "/items/123456789012345678"
show TypedApp, "two ints", "GET", "/users/3/posts/4"
show TypedApp, "second not int", "GET", "/users/3/posts/x"
show TypedApp, "typed on and filter", "GET", "/orders/21"
show TypedApp, "typed on miss", "GET", "/orders/x"
show TypedApp, "no fallback 404", "GET", "/only/1.5"
show TypedApp, "empty segment", "GET", "/only/"
puts "digits: #{Road.digits?("")} #{Road.digits?("0")} #{Road.digits?("12a")} #{Road.digits?("999999999999999999")}"
