proc read_level(level: Int) -> Result[Int] {
  if level < 0 { fail "invalid level" }
  Ok(level)
}
proc show_level(level: Int) {
  let current = read_level(level)?
  if current > 0 { print $current }
}
proc other_level() -> Result[Unit] {
  return
}
let mode = "show"
let outcome = match mode {
  "other" => other_level()
  else => show_level(-1)
}
if let Err(problem) = outcome { print $problem.message }
