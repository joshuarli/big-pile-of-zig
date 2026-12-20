proc unwind(n: Int) -> Result[Unit] {
  if n == 0 { return Ok() }
  defer unwind(n - 1)
  Ok()
}

let depth = args[0].parse_int()?
unwind(depth)?
print "done"
