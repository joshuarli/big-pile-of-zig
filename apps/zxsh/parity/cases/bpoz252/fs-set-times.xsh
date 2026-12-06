tempdir dir {
  let target = fp"{dir}/file.txt"
  target.write("data")
  fs.set_times(target, mtime_ns: 1700000000123456789, follow_symlinks: false)?
  let stat = fs.stat(target)?
  print "mtime ${stat.mtime_ns}"
  fs.set_times(target, atime_ns: 1600000000000000000)?
  let again = fs.stat(target)?
  print "atime ${again.atime_ns} mtime ${again.mtime_ns}"
  fs.set_times(target, atime_sec: 1500000000, atime_nsec: 5, mtime_sec: 1400000000)?
  let third = fs.stat(target)?
  print "atime ${third.atime_ns} mtime ${third.mtime_ns}"
  fs.set_times(target, mtime_sec: -86400)?
  print "before epoch ${fs.stat(target)?.mtime_ns}"
  fs.set_times(target, mtime_ns: null, atime_ns: null)?
  print "unchanged ${fs.stat(target)?.mtime_ns}"
  fs.set_times(target, mtime_now: true)?
  print "now later ${fs.stat(target)?.mtime_ns > 1700000000000000000}"
  let link = fp"{dir}/link"
  link.symlink(to: target)?
  fs.set_times(link, mtime_ns: 1300000000000000000)?
  print "link ${fs.stat(link, follow_symlinks: false)?.mtime_ns} target ${fs.stat(target)?.mtime_ns > 1300000000000000000}"
  fs.set_times(link, mtime_ns: 1200000000000000000, follow_symlinks: true)?
  print "followed ${fs.stat(target)?.mtime_ns}"
  for attempt in [1, 2, 3, 4, 5] {
    let outcome = if attempt == 1 {
      fs.set_times(target, mtime_ns: 1, mtime_now: true)
    } else if attempt == 2 {
      fs.set_times(target, atime_nsec: 3)
    } else if attempt == 3 {
      fs.set_times(target, mtime_sec: 1, mtime_nsec: 1000000000)
    } else if attempt == 4 {
      fs.set_times(target, atime_ns: 1, atime_sec: 2)
    } else {
      fs.set_times(fp"{dir}/missing", mtime_ns: 1)
    }
    match outcome {
      Ok(_) => print "ok"
      Err(failure) => print "failed: ${failure.message.replace(f"{dir}", with: "DIR")}"
    }
  }
}
