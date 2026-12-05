enum Event { Pulse(List[Int]), A, B, C, D, E, F, Missing }
enum Alternative { OtherPulse(List[Int]) }
proc flag(label: Str, allowed: Bool, broken = false) [io, error] -> Result[Bool] {
  print $label
  fail "guard failed" when broken
  return Ok(allowed)
}
proc route(event: Any) [io, error] -> Result[Unit] {
  let bound = 17
  match event {
    A if flag("unselected guard", true)? => print "A"
    Pulse([bound, 0]) => print f"literal {bound}"
    B => print "B"
    Pulse([value, _]) if flag(f"guard {value}", value > 0, broken: value == 8)? => print f"positive {value}"
    C => print "C"
    D => print "D"
    E => print "E"
    F => print "F"
    Pulse([value, _]) => print f"next {value}"
    else => print "fallback"
  }
  assert bound == 17
  return Ok()
}
route(Pulse([5, 0]))?
route(Pulse([7, 1]))?
route(Pulse([-3, 1]))?
route(F)?
route(Missing)?
route(Pulse([]))?
route(OtherPulse([5, 0]))?
route("text")?
match route(Pulse([8, 1])) {
  Ok(_) => print "missed error"
  Err(problem) => print $problem.message
}
