type Point = {x: Int}
pure point(flag: Bool) -> Point {
  if flag { return Point(x: 1) } else { Point(x: 2) }
}
pure maybe(flag: Bool) -> Int? {
  if flag { return null } else { 5 }
}
pure items(flag: Bool) -> List[Int] {
  if flag { return [1] } else { [2, 3] }
}
proc cleaned(flag: Bool) [] -> Int {
  defer { print "cleanup" }
  if flag { return 8 } else { 9 }
}
print ${point(true).x} ${point(false).x}
print ${maybe(true) ?? 0} ${maybe(false) ?? 0}
print ${items(true).len()} ${items(false).len()}
print ${cleaned(true)} ${cleaned(false)}
