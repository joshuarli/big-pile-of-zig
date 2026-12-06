# A Map schema converts a decoded object and reports the first bad entry.
let counts = json.decode(r"""{"a": 1, "b": 2}""")?.require(Map[Str, Int])?
print (counts.len())
print (counts["b"])
let bad = json.decode(r"""{"a": "x"}""")?.require(Map[Str, Int])
match bad {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let keys = json.decode(r"""{"a": 1}""")?.require(Map[Int, Int])
match keys {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let notmap = json.decode("[1]")?.require(Map[Str, Int])
match notmap {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
