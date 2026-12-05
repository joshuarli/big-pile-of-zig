proc released(lock: FsLock) [fs] -> Bool { fs.unlock(lock) is Err(_) }
tempdir dir {
  var saved: FsLock? = null
  with held = fs.lock(fp"{dir}/held")? { saved = held }
  print ${released(saved.require()?)}
}
