proc partial(dir: Path) [fs, error] {
  with held = fs.lock(fp"{dir}/partial")?,
       root = fs.open_root(fp"{dir}/absent")? {
    print "unreachable"
  }
}
proc body_fails(lock: FsLock) [fs, error] -> Result[Unit] {
  with held = lock {
    defer { print "defer ran" }
    fail "body stays primary"
  }
}
tempdir dir {
  let failed = try {
    partial(dir)
    0
  }
  print ${failed is Err(_)}
  let recovered = fs.lock(fp"{dir}/partial", nonblocking: true)?
  fs.unlock(recovered)?
  let held = fs.lock(fp"{dir}/body")?
  match body_fails(held) {
    Ok(_) => print "ok"
    Err(e) => print $e.message
  }
  print ${fs.unlock(held) is Err(_)}
  var visits = 0
  for i in [1, 2] {
    with held = fs.lock(fp"{dir}/loop", nonblocking: true)? {
      visits += i
      continue when i == 1
      break
    }
  }
  print $visits
  let available = fs.lock(fp"{dir}/loop", nonblocking: true)?
  fs.unlock(available)?
}
