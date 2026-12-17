error E = Triple(zulu: Int, mike: Str, alpha: Bool) | Pair(second: Str, first: Str)

proc main() {
  let a = E.Triple(1, alpha: true, mike: "m")
  let b = E.Triple(1, "m", alpha: false)
  let c: E = .Pair(second: "s", first: "f")
  let d: E = .Pair("s", first: "f")
  assert a == E.Triple(1, "m", true)
  assert b == E.Triple(1, "m", false)
  assert c == d
  print "ok"
}
