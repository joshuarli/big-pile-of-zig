proc run_it(s: SshSession) [error] {
  let _ = ssh.exec(s, 1, {})
}
print "unreachable"
