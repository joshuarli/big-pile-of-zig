let r = Err(Err("inner"))
print ${r is Err(_)}
match r {
  Err(inner) => print ${inner is Err(_)}
  Ok(_) => print "ok"
}
