proc conv(text: Str) [error] -> Result[Int] {
  let value = text as Int
  Ok(value)
}
print ${conv("42")?}
let r = conv("x")
if let Err(e) = r { print "err" }
print ${conv(" 7")?}
