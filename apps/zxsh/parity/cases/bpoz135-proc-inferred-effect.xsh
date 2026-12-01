proc observe(value) { let _ = value; print "observed" }
proc denied() [] -> Result[Unit] { observe(3)? }
