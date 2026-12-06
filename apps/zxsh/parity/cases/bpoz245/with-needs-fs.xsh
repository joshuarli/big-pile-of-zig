proc open(options: Record) [error] -> Result[Bool, Error] {
  with session = ssh.connect(options)? {
    return Ok(ssh.info(session)?.usable)
  }
  Ok(false)
}
