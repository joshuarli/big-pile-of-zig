proc scan() [error] -> Result[List[Int], Str] {
  Err("missing")
}
proc note(message: Str) [io] -> Unit {
  print $message
}
let found = scan() ?? { |failure|
  note("scan failed")
  []
}
print found.len()
