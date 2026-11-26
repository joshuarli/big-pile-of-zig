pure errno_of(result: Result[Any, Error]) -> Int {
  if let Err(failure) = result { return failure.errno ?? -1 }
  return 0
}
print f"{errno_of(unix.signal_setup(["KILL"]))} {errno_of(unix.signal_setup(["STOP"]))} {errno_of(unix.signal_setup(["CHLD"]))}"
