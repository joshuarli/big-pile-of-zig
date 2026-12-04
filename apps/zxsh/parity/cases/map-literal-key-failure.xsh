error BuildError = Stopped(message: Str)
proc key() [io] -> Result[Str, BuildError] {
  print "key"
  return Err(BuildError.Stopped(message: "stop map"))
}
proc value() [io] -> Int { print "value"; return 1 }
let values = {["first"]: value(), [key()?]: value(), later: value()}
print values.len()
