proc announce(value) [io] { print $value }
proc announce_integer(value: Int) [io] -> Result[Unit] { print $value }
proc announce_text(value: Str) [io] -> Result[Unit] { print $value }
let _ = announce(42)?
let _ = announce("demo")?
let _ = announce_integer(42)?
let _ = announce_text("demo")?
print "complete"
