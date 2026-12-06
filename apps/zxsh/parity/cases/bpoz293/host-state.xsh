let up = unix.uptime_seconds()?
print ${up > 0}
let load = unix.load_average()?
print ${load.one >= 0.0 and load.five >= 0.0 and load.fifteen >= 0.0}
match unix.read_utmp() {
  Ok(records) => print f"utmp {records.len()}"
  Err(failure) => print f"utmp: {failure.message}"
}
match unix.read_utmp(p"/nonexistent/utmp") {
  Ok(records) => print f"missing {records.len()}"
  Err(failure) => print f"missing: {failure.message}"
}
match unix.read_utmp(path: p"/nonexistent/utmp") {
  Ok(records) => print f"named {records.len()}"
  Err(failure) => print f"named: {failure.message}"
}
match unix.set_hostname("zxsh-parity-never") {
  Ok(_) => print "hostname changed"
  Err(failure) => print f"hostname: {failure.message} {failure.errno ?? -1}"
}
test.error_kind(unix.read_utmp(), "unsupported")?
test.error_kind(unix.set_hostname("zxsh-parity-never"), "unix-set-hostname")?
