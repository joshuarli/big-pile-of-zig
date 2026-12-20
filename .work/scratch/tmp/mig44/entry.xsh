##! Mixed enum and record migration fixture.
use choice as c
## A name.
export type Name = {name: Str}
let _ = record.require({name: "café"}, {name: "Str"})? # retained receiver
let choice: c.Choice = c.Selected(7)
print "café"
match choice { c.Selected(number) => print $number; c.Empty => print "empty" }
