proc announce(value: Int) [io] -> Result[Unit] { print $value }
let _ = announce(42)?
print "complete"
