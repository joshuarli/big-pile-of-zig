proc label() -> Str { print "label"; "operation" }
ctx label() { print "body" }
ctx "enclosing" { ctx f"{"not an integer".parse_int()?}" { print "skipped" } }
