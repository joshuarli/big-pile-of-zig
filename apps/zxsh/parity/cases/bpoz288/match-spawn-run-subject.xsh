match spawn run xsh-definitely-missing-command-bpoz288 {
  Err(error) => print "spawn failed"
  Ok(_) => print "spawned"
}
match spawn run true > /definitely/missing/xsh-spawn-output {
  Err(error) => print "redirect failed"
  Ok(_) => print "redirected"
}
match spawn run true {
  Err(_) => print "true failed"
  Ok(handle) => {
    let status = wait handle
    print f"true waited {status is Ok(_)}"
  }
}
