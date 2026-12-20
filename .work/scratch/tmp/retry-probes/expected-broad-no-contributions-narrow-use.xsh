error LocalError = Failed(message: Str)
proc take_typed(value: Result[Unit, LocalError]) { print "typed" }
let result: Result[Unit, Error] = retry [] { }
take_typed(result)
