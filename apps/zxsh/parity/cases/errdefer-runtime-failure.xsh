proc pick(items: List[Int]) -> Int {
  errdefer { print "errdefer" }
  items[3]
}

let caught = try { pick([1]) }
print "never"
