# A Set schema builds a set from a list and refuses a repeated element.
let s = json.decode("[2, 1]")?.require(Set[Int])?
print (s == set.from([1, 2]))
let rep = json.decode(r"""["a", "a"]""")?.require(Set[Str])
match rep {
  Ok(v) => print (v.len())
  Err(e) => print (e.message)
}
let late = json.decode(r"""["a", "b", 3, "a"]""")?.require(Set[Str])
match late {
  Ok(v) => print (v.len())
  Err(e) => print (e.message)
}
let wrong = json.decode(r"""["a", 1]""")?.require(Set[Str])
match wrong {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let scalar = json.decode("3")?.require(Set[Int])
match scalar {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
