proc infer_equality() -> Bool {
  let a = []
  let b = [1]
  let c = a == b
  let d = a + [2]
  d == [2] and ! c
}

proc main() {
  assert infer_equality()
  let empty = [@[], @[]]
  assert empty == []
  assert empty + ["ready"] == ["ready"]
  let list_any: Any = []
  assert list_any == []
  let scalar_any: Any = 1
  assert !(scalar_any == [])
  assert !(list_any == [1])
  print "ok"
}
