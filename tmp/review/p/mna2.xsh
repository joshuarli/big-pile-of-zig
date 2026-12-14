let s = "zz"
let r = try {
  match s {
    "a" => print "a"
  }
}
print (r is Err)
match r {
  Ok(_) => print "ok"
  Err(e) => print e.message
}
