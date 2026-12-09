type Payload = {used: Int, name: Str}
enum Details { Queue(Payload), Memory(Int), Empty }
proc show(details: Details) [io] {
  if let .Queue(queue) = details {
    print f"queue {queue.used} {queue.name}"
  } else {
    print "not a queue"
  }
  if let .Memory(size) = details {
    print f"memory {size}"
  }
}
show(.Queue(Payload(used: 3, name: "q")))
show(.Memory(42))
show(.Empty)
let records: List[Details] = [.Memory(7)]
if let .Memory(size) = records[0] {
  print f"first {size}"
}
