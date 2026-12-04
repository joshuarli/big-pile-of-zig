pure computed(container) {
  1 - 2 in container
}

let unsigned: Map[UInt, Int] = {[0]: 7}
print "before"
let captured = try { computed(unsigned) }
print "after"
