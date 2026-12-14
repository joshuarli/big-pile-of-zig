let ready = unix.poll_fds([{fd: 1, events: ["writable"]}, {fd: 2147483647, events: ["readable"]}], 0ms)?
assert ready == [{fd: 1, events: ["writable"]}, {fd: 2147483647, events: ["invalid"]}]
let invalid = unix.poll_fds([{fd: -1, events: ["readable"]}], 0ms)
if let Err(failure) = invalid { print (failure.message) }
