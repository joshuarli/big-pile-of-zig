pure one(n: Int) -> Result[Int] {
  Ok(n)
}
proc f() [error, process] {
  let h = spawn (process.command_argv("true", ["true"]))?
  let s = wait h
}
f()
