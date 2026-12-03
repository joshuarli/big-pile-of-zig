type Box[T] = {values: Map[T] = {}}
type Words = Box[Str]
let w = Words()
print "ok"
