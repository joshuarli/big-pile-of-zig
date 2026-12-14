error Failure = Missing | Bad(message: Str)
proc fieldless() [error] { Err(Failure.Missing()) }
proc named() [error] -> Result[Int] { return Err(Failure.Bad(message: "bad")) }
let missing = fieldless()
let bad = named()
match missing {
  Ok(_) => print "missing ok"
  Err(_) => print "missing error"
}
match bad {
  Ok(_) => print "bad ok"
  Err(Failure.Bad {message}) => print $message
  Err(_) => print "other error"
}
