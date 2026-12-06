error E = Missing(file: Str) | Bad
pure f(n: Int) -> Result[Int, E] {
  if n == 0 { return Err(E.Missing(file: "x")) }
  if n == 1 { return Err(E.Bad("b")) }
  Ok(n)
}
proc probe(n: Int) [io, error] {
  match f(n) {
    Ok(v) => print "ok ${v}"
    Err(e) => {
      let missing = e is .Missing {..}
      let bad: Bool = e is .Bad {..}
      print "${missing} ${bad}"
      print "${e is .Missing {file: "x"}} ${e is .Missing {file: "y"}} ${e is .Missing {file: _}}"
      print "${e is .Missing} ${e is E.Bad {..}}"
      if e is .Bad {..} { print "bad branch" } else { print "other branch" }
      if e is .Missing { print "missing block" }
      assert e is .Missing {..} or e is .Bad {..}
      print "asserted"
    }
  }
}
probe(0)
probe(1)
probe(2)
let held: E = E.Bad("b")
assert !(held is .Missing {..})
assert held is .Bad {..}
print "done"
