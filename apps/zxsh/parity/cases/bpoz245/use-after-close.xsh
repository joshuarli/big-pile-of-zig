proc probe(options: Record) [error] {
  let session = ssh.connect(options)?
  ssh.close(session)?
  let _ = ssh.info(session)?
}
