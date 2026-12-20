let a: Result[Int] = Err(error.failure("msg"))
match a {
  Ok(_) => print "ok"
  Err(error) => {
    print (error.failure(message: error.message).message)
    let failed = error.fail(error.message)
    print (failed is Err(_))
  }
}
