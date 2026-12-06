proc check() [process] -> Result[Unit] {
  let status = run true
  guard status else {
    return error.fail("true failed")
  }
  let failed = run false
  print "${status.ok} ${failed.ok}"
}
check()?
