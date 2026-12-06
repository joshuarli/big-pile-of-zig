let root = fs.tempdir()?
let loc = root.host_path()?
let key = fp"{loc}/key"
key.write("not a key")?
key.chmod(0o600)?
let base = {host: "127.0.0.1", port: 1, user: "u", host_key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}
proc open(options: Record) [error, fs] -> Result[Bool, Error] {
  with session = ssh.connect(options)? {
    return Ok(ssh.info(session)?.usable)
  }
  Ok(false)
}
print (open({}) is Ok(_))
if let Err(e) = ssh.connect({...base, key: fp"/nonexistent/key"}) {
  print f"{e.message} {ssh.certainty(e)}"
}
if let Err(e) = ssh.connect({...base, key: key}) {
  print f"{e.message} {ssh.certainty(e)}"
}
let results = ssh.connect_all({targets: [{...base, key: key}, {...base, key: key}], jobs: 2})?
print results.len() (results[0] is Err(_)) (results[1] is Err(_))
if let Err(e) = ssh.connect_all({targets: [], jobs: 0}) { print $e.message }
let _ = open({...base, key: key})?
