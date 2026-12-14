enum Event { Number(Int) }
proc route(x: Any) [io] {
  match x { Number => print "number" }
}
route(Number(1))
