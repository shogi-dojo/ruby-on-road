# The hello app on MummyNG (shogi-dojo/mummy v0.7.0-dojo.1), for the same ab load.
# nim c --mm:orc --threads:on -d:release --path:../mummy/src examples/board/load/mummy_hello.nim
import std/[os, strutils], mummy, mummy/routers

proc hello(request: Request) =
  var headers: HttpHeaders
  headers["Content-Type"] = "text/plain"
  request.respond(200, headers, "Hello, " & request.pathParams["name"] & "!")

var router: Router
router.get("/hello/@name", hello)

let workers = parseInt(getEnv("WORKERS", "1"))
let server = newServer(router, workerThreads = workers)
server.serve(Port(parseInt(getEnv("PORT", "4591"))), getEnv("BIND", "127.0.0.1"))
