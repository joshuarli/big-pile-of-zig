pure cmd(n: Int) -> Result[Command] {
  Ok(process.command_argv("true", ["true"]))
}
proc f() [error, process] {
  let h = spawn (cmd(1)?)?
  let h2 = spawn (cmd(1)?
  )?
  print "ok"
}
f()
proc g() [error, process] {
  let h = spawn process.command_argv("true", ["true"])?
  let hs = [h]
  let s = wait (hs.get(0)?)
  print "waited"
}
g()
