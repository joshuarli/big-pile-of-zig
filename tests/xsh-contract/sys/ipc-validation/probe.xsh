pure errno_of(result: Result[Any, Error]) -> Int {
  if let Err(failure) = result { return failure.errno ?? -1 }
  return 0
}
if system.uname()?.sysname == "Linux" {
  let bad_name = b"missing\0suffix"
  let bad_queue = b"/missing\0suffix"
  print f"{errno_of(linux.posix_semaphore_value(bad_name))} {errno_of(linux.posix_message_queue_messages(bad_queue))}"
  print f"{errno_of(linux.system_v_semaphore_element(-1, 0))} {errno_of(linux.system_v_semaphore_element(0, -1))} {errno_of(linux.system_v_semaphore_element(2147483648, 0))} {errno_of(linux.system_v_semaphore_element(0, 2147483648))}"
} else {
  print "not-run: Linux IPC"
}
