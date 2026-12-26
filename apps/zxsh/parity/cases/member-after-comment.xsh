# Comment lines and blank lines may stand between an expression and the `.name` that continues it.
type Point = {x: Int}

let start: Map[Str] = {a: "b"}
let chained = start
  .set("c", "")  # at the end of a line
  # a note
  .set("d", "")

  # one more, with .set("e", "") in it
  # and another

  .set("f", "")
print $chained.len()

let point = Point(x: 4)
let x = point
  ## Not a doc comment here.
  .x
print $x

# In an arm the chain goes on too, and the next arm still begins its own line.
proc size(m: Map[Str]) -> Int {
  let n = match m.len() {
    1 => m
      # still the first arm
      .set("c", "")
      .len()
    # the second
    else => 0
  }
  n
}
print ${size(start)} ${size(chained)}
