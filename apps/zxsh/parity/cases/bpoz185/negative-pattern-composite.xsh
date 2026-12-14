enum Event { Reading(Float), Numbers(List[Int]) }
match Reading(-1.5) { Reading(-1.5) => print "float"; else => print "other" }
match Numbers([-2, 0]) { Numbers([-2, n]) => print $n; else => print "other" }
