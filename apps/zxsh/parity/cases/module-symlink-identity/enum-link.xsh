use kinds as left
use kinds_link as right
pure depth(kind: left.Kind) -> Int {
  match kind {
    right.File | right.Binary => return 0
    right.Tree(value) => return value
  }
}
assert depth(right.Tree(4)) == 4
assert depth(left.File) == 0
print ok
