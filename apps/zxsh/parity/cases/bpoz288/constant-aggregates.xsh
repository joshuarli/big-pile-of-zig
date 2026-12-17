enum Mood { Calm, Loud }
type Entry = {mood: Mood, names: List[Str], sizes: Set[Int], tags: Set[Str]}
const entries: List[Entry] = [
  {mood: Calm, names: ["a", "b"], sizes: set.from([3, 1, 3]), tags: set.from(["x", "y"])},
  {mood: Loud, names: ["c"], sizes: set.from([]), tags: set.from(["z"])},
]
assert entries.len() == 2
let first = entries[0]
match first.mood {
  Calm => {}
  Loud => exit 1
}
assert first.sizes.len() == 2
assert 3 in first.sizes
assert !(2 in first.sizes)
assert "x" in first.tags
assert first.names[0] == "a"
let second = entries[1]
match second.mood {
  Loud => {}
  Calm => exit 1
}
assert second.sizes.len() == 0
assert "z" in second.tags
print "ok"
