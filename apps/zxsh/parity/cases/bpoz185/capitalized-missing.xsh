proc route(x: Any) [io] {
  match x { Missing => print "missing" }
}
route(1)
