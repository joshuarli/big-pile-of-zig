error Problem = Bad(message: Str)
proc text() -> Result[Unit, Str] { Err("text") }
proc family() -> Result[Unit, Problem] { Err(Problem.Bad("family")) }
proc ordinary() -> Result[Unit] { fail "ordinary" }
proc ok_tail(callback) { callback(); Ok(1) }
proc asserted(callback) { assert true; callback(); 2 }
match ok_tail(text) { Err(e) => print $e.message; Ok(_) => print "miss" }
match ok_tail(family) { Err(e) => print $e.message; Ok(_) => print "miss" }
match ok_tail(ordinary) { Err(e) => print $e.message; Ok(_) => print "miss" }
match asserted(text) { Err(e) => print $e.message; Ok(_) => print "miss" }
match asserted(family) { Err(e) => print $e.message; Ok(_) => print "miss" }
match asserted(ordinary) { Err(e) => print $e.message; Ok(_) => print "miss" }
proc declared(callback) -> Result[Int] { callback(); 3 }
match declared(ordinary) { Err(e) => print $e.message; Ok(_) => print "miss" }
proc succeeds() -> Result[Unit, Str] { Ok() }
match ok_tail(succeeds) { Err(e) => print $e.message; Ok(value) => print $value }
match asserted(succeeds) { Err(e) => print $e.message; Ok(value) => print $value }
proc raw(callback) { callback(); 4 }
match raw(family) { Err(_) => print "family"; Ok(value) => print $value }
proc cleaned(callback) { defer { print "cleanup" }; callback(); Ok(5) }
match cleaned(text) { Err(e) => print $e.message; Ok(value) => print $value }
proc stops(callback) { assert false; callback(); 6 }
match stops(text) { Err(_) => print "assertion"; Ok(value) => print $value }
