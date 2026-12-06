##! Unit-returning exports.
## Does nothing.
export proc idle(v: Int) [] { }
## Succeeds with Unit.
export proc settle(v: Int) [error] -> Result[Unit, Error] { Ok() }
## Prints a line.
export proc say(v: Int) [io] { print "said" }
