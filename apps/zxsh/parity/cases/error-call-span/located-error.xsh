proc read(values: List[Int]) [error] -> Bytes {
  let value = bytes.from_ints(values)
  value?
}
let _ = read([256])
