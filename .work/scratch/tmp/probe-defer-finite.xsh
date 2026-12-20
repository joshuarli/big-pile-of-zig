proc unwind(n: Int) -> Result[Unit] {
  defer {
    if n > 0 { unwind(n - 1)? }
  }
  Ok()
}

unwind(40)?
print "done"
