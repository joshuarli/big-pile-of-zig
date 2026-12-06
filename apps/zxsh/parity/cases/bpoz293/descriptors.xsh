let root = fs.tempdir()?.host_path()?
let file = fp"{root}/data"
file.write("abcdef")
let source = unix.open_fd(file, nonblock: false)?
let saved = unix.duplicate_fd(source, min_fd: 100)?
print ${saved >= 100 and saved != source}
print ${unix.read_fd(source, 2)? == b"ab"}
print ${unix.read_fd(saved, 2)? == b"cd"}
let low = unix.duplicate_fd(source)?
print ${low >= 3}
unix.close_fd(low)?
unix.close_fd(saved)?
for entry in [{label: "negative", fd: -1, min: 3}, {label: "wide", fd: 2147483648, min: 3}, {label: "min negative", fd: source, min: -1}, {label: "min wide", fd: source, min: 2147483648}, {label: "closed", fd: 2147483647, min: 3}] {
  let label = entry.label
  match unix.duplicate_fd(entry.fd, min_fd: entry.min) {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
print ${unix.fd_info(source)?.flags.join(" ")}
unix.set_fd_flags(source, ["nonblock", "append"])?
print ${unix.fd_info(source)?.flags.join(" ")}
unix.set_fd_flags(source, [])?
print ${unix.fd_info(source)?.flags.join(" ")}
match unix.set_fd_flags(source, ["bogus"]) {
  Ok(_) => print "bogus: ok"
  Err(failure) => print f"bogus: {failure.message}"
}
match unix.set_fd_flags(-1, []) {
  Ok(_) => print "negative: ok"
  Err(failure) => print f"negative: {failure.message}"
}
match unix.set_fd_flags(2147483647, []) {
  Ok(_) => print "closed: ok"
  Err(failure) => print f"closed: {failure.message}"
}
unix.close_fd(source)?
test.error_kind(unix.duplicate_fd(-1), "unix-duplicate-fd")?
test.error_kind(unix.duplicate_fd(2147483647), "unix-duplicate-fd")?
test.error_kind(unix.set_fd_flags(0, ["bogus"]), "invalid-argument")?
test.error_kind(unix.set_fd_flags(-1, []), "invalid-argument")?
test.error_kind(unix.set_fd_flags(2147483647, []), "unix-set-fd-flags")?
