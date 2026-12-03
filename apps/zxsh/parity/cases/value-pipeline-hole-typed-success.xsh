error Stop = Stopped(message: Str)
proc number() [] -> Result[Int, Stop] { Ok(7) }
proc done() [] -> Result[Unit, Stop] { Ok() }
assert number()? == 7
done()?
