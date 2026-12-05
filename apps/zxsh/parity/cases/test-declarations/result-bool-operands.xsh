error Trouble = Missing(name: Str)
proc probe(name: Str) -> Result[Bool] {
  if name == "" { fail "empty name" }
  name == "present"
}
let no: Result[Bool, Trouble] = Ok(false)
let bad: Result[Bool, Trouble] = Err(Trouble.Missing(name: "bad"))
let yes: Result[Bool, Trouble] = Ok(true)
var value = 7
if (no and bad) or yes { value += 1 }
if !no and probe("present") { value += 10 }
while probe("absent") or (no and bad) { value = 0 }
print $value
if probe("") or yes { print "unreachable" }
