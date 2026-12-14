error E = Bad | Worse
proc a() -> Result[Int, E] { fail .Worse }
match a() { Ok(v) => print "ok"; Err(e) => print "${e is E.Worse}" }
