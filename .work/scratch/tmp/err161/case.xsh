let a: Result[Int] = Err(error.failure("msg"))
match a {
  Ok(_) => print "ok"
  Err(error) => print (error.failure(error.message).message)
}
