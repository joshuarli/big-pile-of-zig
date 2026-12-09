let fd = unix.open_fd(p"/dev/null")?
assert !unix.isatty(fd)
assert !unix.isatty(fd: -1)
assert !unix.isatty(2147483648)
unix.close_fd(fd)?
assert !unix.isatty(fd)
