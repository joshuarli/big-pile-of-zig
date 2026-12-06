proc run_it(s: SshSession) [error] {
  let _ = ssh.exec(s, "true", "options")
}
print "unreachable"
