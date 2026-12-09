-- The users scenario's request mix without think time: / , /posts/:id and /api/posts/:id
-- about a third each, and 3% POST /posts (each answers 303, which wrk counts as non-2xx).
local post_body = "title=Load&body=Posted+by+wrk."
local post_headers = {["Content-Type"] = "application/x-www-form-urlencoded"}
local n = 0
function setup(thread) n = n + 1; thread:set("seed", n) end
function init(args) math.randomseed(os.time() + (seed or 0) * 7919) end
function request()
  local r = math.random(100)
  if r <= 32 then return wrk.format("GET", "/") end
  local id = math.random(10000)
  if r <= 64 then return wrk.format("GET", "/posts/" .. id) end
  if r <= 97 then return wrk.format("GET", "/api/posts/" .. id) end
  return wrk.format("POST", "/posts", post_headers, post_body)
end
