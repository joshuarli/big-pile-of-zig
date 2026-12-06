pure constants() -> Int {
  linux.net_constants().AF_INET6
}
proc open() [process] -> Result[Int] {
  linux.socket(2, 1)
}
proc close(fd: Int) [process] -> Result[Int] {
  linux.shutdown(fd, 2)?
  Ok(fd)
}
print "${constants()}"
