pure probe(s: SshSession) -> Bool {
  ssh.exec(s, "true", {}) is Ok(_)
}
print "unreachable"
