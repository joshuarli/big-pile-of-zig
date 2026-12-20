let result: Result[Unit, AssertionError] = retry [] { assert false }
match result { Ok(_) => print "ok"; Err(AssertionError.Failed {message}) => print "assert"; Err(_) => print "other" }
