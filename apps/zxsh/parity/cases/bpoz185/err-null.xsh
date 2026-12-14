let r = Err(null)
print ${r is Err(_)}
match r {
  Err(item) => assert item == null
  Ok(_) => print "ok"
}
