proc run_it(s: SshSession) [error] -> Int {
  let r = ssh.exec(s, "true", {timeout_ms: 100, env: {LC_A: "b"}})?
  let out: Bytes = r.stdout
  let err: Bytes = r.stderr
  let signal: Str = r.signal
  let missing: Bool = r.missing
  print (out.len()) (err.len()) $signal $missing
  r.exit_code
}
print "checked"
