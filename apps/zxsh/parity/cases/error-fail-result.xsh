pure invalid(detail: Str) -> Result[Unit] { return error.fail(detail) }
let saved = invalid("first")
let _ = error.fail(message: "another")
print "before"
saved?
