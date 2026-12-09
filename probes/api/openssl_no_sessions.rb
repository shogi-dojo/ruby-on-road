# An app that uses openssl but not sessions must compile natively. Road's session store
# used to stay nil without sessions, and Spinel bound the store.load(ctx) call on it to
# OpenSSL::X509::Certificate.load by name, refusing the program. The store is now
# always an object, a no-op SessionStore until sessions replaces it.
require "openssl"
require_relative "../../lib/road"
require_relative "support"

class SignedApp < Road
  get "/mac" do
    json({ "mac" => OpenSSL::HMAC.hexdigest("SHA256", "key", "message") })
  end

  get "/session" do
    session["seen"] = "yes" # sessions are off
    text "unreachable"
  end
end

show SignedApp, "hmac", "GET", "/mac"
show SignedApp, "no sessions", "GET", "/session"
