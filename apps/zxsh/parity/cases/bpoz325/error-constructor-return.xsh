error InvalidObservation = QueueStatus
type Obj = {a: Int}
proc f(flag: Bool) [error] -> Obj {
  if flag { return Err(InvalidObservation.QueueStatus("bad"))? }
  Obj(a: 1)
}
proc main() {
  let ok = f(false)
  assert ok.a == 1
  let bad = try { f(true) }
  match bad {
    Ok(_) => { assert false }
    Err(InvalidObservation.QueueStatus {message}) => { assert message == "bad" }
    else => { assert false }
  }
  print "ok"
}
