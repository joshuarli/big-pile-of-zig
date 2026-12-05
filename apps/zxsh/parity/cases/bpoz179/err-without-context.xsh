error CountError = Invalid(count: UInt)
let r = Err(CountError.Invalid(3))
match r {
  Err(CountError.Invalid {count}) => print $count
  Ok(_) => print "ok"
}
match Err("plain") {
  Err(message) => print $message
  Ok(_) => print "ok"
}
let t = Err("plain")
print ${t is Err(_)}
