type Config = {workers: Int}
proc key() [io] -> Str {
  print "key"
  "workers"
}
pure keep(row: Config?) -> Config? { row }
proc probe(row: Config?) [io] -> Result[Any]? { keep(row)?.get(key()) }
assert probe(null) == null
assert probe({workers: 4}) != null
print "done"
