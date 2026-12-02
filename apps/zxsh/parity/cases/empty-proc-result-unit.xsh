proc empty() [io] { print "called" }
let stored: Result[Unit] = empty()
let observed = empty() is Ok(_)
assert stored is Ok(_)
print $observed
