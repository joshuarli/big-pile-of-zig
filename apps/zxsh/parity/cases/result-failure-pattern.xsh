pure stored(fails: Bool) -> Result[Int, Str] {
  if fails { Err("stored failure") } else { Ok(5) }
}
let empty: List[Int] = []
let ordinary = empty |> min()
let typed = stored(true)
let selected = if let Err(problem) = typed { problem } else { "success" }
print $selected
if let Err(_) = stored(false) { print "wrong" } else { print "success" }
if let Err(problem) = ordinary { print ${problem.message} }
var failing = true
while let Err(problem) = stored(failing) {
  print $problem
  failing = false
}
