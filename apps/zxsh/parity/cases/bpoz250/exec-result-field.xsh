proc run_it(s: SshSession) [error] {
  let r = ssh.exec(s, "true", {})?
  print $r.status
}
print "unreachable"
