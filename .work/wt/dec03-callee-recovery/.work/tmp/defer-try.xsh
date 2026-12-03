proc parsed() [error] -> Int { "bad".parse_int()? }
proc reader() [io,error] -> Unit {
 defer {
  let failed: Result[Int] = try { parsed() }
  print ${failed is Err(_)}
 }
}
reader()
