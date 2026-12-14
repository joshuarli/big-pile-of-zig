error Failure = Usage : Bad | Rejected(url: Str)
let v: Result[Int, Failure] = Err(.Rejected(url: "x"))
match v {
  Ok(n) => print $n
  Err(.Usage) => print "usage"
}
