proc make(message: Str) -> Result[Unit] { return error.fail(message) }
var message = "first"
let saved = make(message)
message = "changed"
saved?
