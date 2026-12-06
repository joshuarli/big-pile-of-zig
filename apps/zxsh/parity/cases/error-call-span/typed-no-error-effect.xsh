error ReadError = Refused(message: Str)
proc read() [] -> Int {
  let value: Result[Int, ReadError] = Err(ReadError.Refused("refused"))
  value?
}
read()
