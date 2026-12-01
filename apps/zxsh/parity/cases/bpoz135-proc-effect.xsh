proc show(value) [io] -> Result[Unit] { let _ = value; print "shown" }
proc denied() [] -> Result[Unit] { show(4)? }
