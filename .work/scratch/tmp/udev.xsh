proc work() -> Result[Unit, Error] { fail "bad" }
proc help() -> Unit { print "help" }
proc dispatch(command: Str) [io, error] {
  match command {
    "work" => work()
    else => help()
  }
}
dispatch("help")
