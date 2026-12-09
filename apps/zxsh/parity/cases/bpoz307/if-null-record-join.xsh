type Loc = {index: Int, offset: Int}
pure locate(argv: List[Str]) -> Loc? {
  var found: Loc? = null
  var index = 0
  while index < argv.len() {
    if argv[index] == "-c" {
      found = if index + 1 < argv.len() { {index: index + 1, offset: 0} } else { null }
      index += 2
      continue
    }
    index += 1
  }
  found
}
let hit = locate(["a", "-c", "x"])
print (hit?.index ?? -1)
let miss = locate(["a", "-c"])
print (miss?.index ?? -1)
let n = 3
let o = if n > 1 { {index: n, offset: 2} } else { null }
print (o?.offset ?? -1)
let p = if n > 5 { {index: n, offset: 2} } else { null }
print (p == null)
