pure errno_of(result: Result[Any, Error]) -> Int {
  if let Err(failure) = result { return failure.errno ?? -1 }
  return 0
}
print f"{errno_of(unix.poll_fds([{fd: -1, events: ["readable"]}]))} {errno_of(unix.poll_fds([{fd: 2147483648, events: ["readable"]}]))}"
print f"{errno_of(unix.poll_fds([{fd: 0, events: ["unknown"]}]))} {errno_of(unix.poll_fds([{fd: 0, events: []}, {fd: 0, events: ["readable"]}]))}"
