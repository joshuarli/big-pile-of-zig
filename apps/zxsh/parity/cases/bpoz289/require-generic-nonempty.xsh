# A NonEmpty schema validates a decoded list or a typed one.
pure argv(words: List[Path]) -> List[Path] {
  words
}

let ne = json.decode(r"""["x"]""")?.require(NonEmpty[Str])?
print (ne.first())
let empty = json.decode("[]")?.require(NonEmpty[Str])
match empty {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let mixed = json.decode(r"""["x", 1]""")?.require(NonEmpty[Str])
match mixed {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let scalar = json.decode("3")?.require(NonEmpty[Str])
match scalar {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let sequence = argv([p"seq", p"1"]).require(NonEmpty[Path])?
print (sequence.first())
let none = argv([]).require(NonEmpty[Path])
match none {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
