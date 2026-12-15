var environment: Map[Str, Bytes] = {}
environment = environment.set("ZX_A", b"one")
environment = environment.set("ZX_B", b"t\xffo")
let script = "printf '%s|' \"$ZX_A\"; printf '%s' \"$ZX_B\" | od -An -tx1 | tr -s ' '"
let command = process.command_argv("/bin/sh", ["sh", "-c", script], env: environment)
let status = process.run(command)?
print status.exited_with(0)
var bad: Map[Str, Bytes] = {}
bad = bad.set("ZX_C", b"a\x00b")
let refused = process.run(process.command_argv("/bin/sh", ["sh", "-c", "true"], env: bad))
match refused {
  Ok(_) => print "ran"
  Err(e) => print "refused: ${e.message}"
}
