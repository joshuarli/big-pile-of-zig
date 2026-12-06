# Origin: XSH tests/xsh/stdlib/unix_process.xsh, validation before redirections.
let command = process.command_argv(p"/usr/bin/true", ["true"], stdout: p"must-not-exist")
let bad_key: Map[Str, Str] = {"BAD=KEY": "value"}
let bad_value: Map[Str, Bytes] = {VALID: b"bad\x00value"}
let empty: Map[Str, Str] = {}
for result in [unix.exec_env(command, bad_key), unix.exec_env(command, bad_value), unix.exec_env(command, empty, "bad\u{0}name"), unix.exec_env(command, empty, block_signals: ["0"]), unix.exec_env(command, empty, block_signals: ["BOGUS"])] {
  if let Err(failure) = result { print (failure.message) } else { print "unexpected Ok" }
}
assert !p"must-not-exist".exists()?
