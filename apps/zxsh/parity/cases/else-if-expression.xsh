proc marker(value: Int) [io] -> Int {
  print $value
  value
}

proc main() [io, error] -> Result[Unit] {
  let chosen: Int = if true { marker(1) } else if false { marker(2) } else { marker(3) }
  let maybe: Str? = "ready"
  let present = maybe != null
  let narrowed: Str = if present { maybe } else if maybe == null { "fallback" } else { maybe }
  print $chosen
  print narrowed
  Ok()
}

main()?
