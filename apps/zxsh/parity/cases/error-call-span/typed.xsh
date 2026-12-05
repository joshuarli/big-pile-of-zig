error ReadError = Refused(message: Str)
proc read() [error] -> Int {
  let value: Result[Int, ReadError] = Err(ReadError.Refused("refused"))
  value?
}
read()
