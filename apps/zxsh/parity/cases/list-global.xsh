# A top-level list grown by a function keeps value semantics: the earlier
# binding still has one item.
var shared: List[Int] = [1]
let before = shared
grow()
grow()
print f"{shared.len()} {before.len()} {shared.get(2)?}"
proc grow() {
  shared += [shared.len()]
}
