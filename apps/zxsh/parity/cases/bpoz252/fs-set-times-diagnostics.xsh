let target = p"x.txt"
fs.set_times(target, atime_ns: "x")?
fs.set_times(target, when: 1)?
fs.set_times(target, mtime_now: 1)?
