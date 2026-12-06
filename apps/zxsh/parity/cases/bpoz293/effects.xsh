pure features() -> List[Str] { return unix.cpu_features() }
pure advise() -> Result[Unit] { return unix.fadvise(0, 0, 0, "normal") }
pure load() -> Result[Float] { return Ok(unix.load_average()?.one) }
pure up() -> Result[Int] { return unix.uptime_seconds() }
pure utmp() -> Result[Int] { return Ok(unix.read_utmp()?.len()) }
pure host() -> Result[Unit] { return unix.set_hostname("x") }
pure uid() -> Result[Unit] { return unix.set_uid(0) }
pure dup() -> Result[Int] { return unix.duplicate_fd(0) }
pure flags() -> Result[Unit] { return unix.set_fd_flags(0, []) }
print "unreached"
