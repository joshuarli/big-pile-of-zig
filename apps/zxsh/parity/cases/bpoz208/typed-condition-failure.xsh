let bad: Result[Bool, Str] = Err("broken")
if bad and true { assert false }
