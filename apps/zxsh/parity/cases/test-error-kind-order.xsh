proc value() [io] -> Result[Int] { print "value"; let bad: Any = true; bad.require(Int) }
proc kind() [io] -> Str { print "kind"; "schema" }
proc message() [io] -> Str { print "message"; "custom" }
test.error_kind(message: message(), value: value(), kind: kind())
print "ok"
