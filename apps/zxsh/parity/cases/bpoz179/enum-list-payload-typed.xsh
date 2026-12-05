enum Event { Pulse(List[Int]), Quiet }
proc show(e: Event) [io] {
  match e {
    Pulse([a, 0]) => print f"zero {a}"
    Pulse([_, b]) => print f"two {b}"
    Pulse(_) => print "other"
    Quiet => print "quiet"
  }
}
show(Pulse([3, 0]))
show(Pulse([3, 4]))
show(Pulse([1]))
show(Quiet)
