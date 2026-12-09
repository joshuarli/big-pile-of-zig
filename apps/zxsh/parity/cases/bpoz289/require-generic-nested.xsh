# Generic schemas nest inside each other and inside a List schema.
type Section = {name: Str, size: Int}
let nested = json.decode(r"""{"outer": {"inner": 1}}""")?.require(Map[Str, Map[Str, Int]])?
print (nested.get("outer")?.get("inner")?)
let any = json.decode(r"""{"a": [1], "b": "x"}""")?.require(Map[Str, Any])?
print (any.len())
let typed = json.decode(r"""{"a": {"name": "n", "size": 3}}""")?.require(Map[Str, Section])?
print (typed["a"].size)
let missing = json.decode(r"""{"a": {"name": "n"}}""")?.require(Map[Str, Section])
match missing {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
let inner = json.decode(r"""{"a": [1, 1]}""")?.require(Map[Str, Set[Int]])
match inner {
  Ok(v) => print (v["a"].len())
  Err(e) => print (e.message)
}
let list = json.decode(r"""[{"a": 1}, {"a": "x"}]""")?.require(List[Map[Str, Int]])
match list {
  Ok(_) => print "ok"
  Err(e) => print (e.message)
}
