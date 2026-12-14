use kinds as left
use kinds_copy as right
pure depth(kind: left.Kind) -> Int {
  match kind {
    right.File | left.Binary => return 0
    left.Tree(value) => return value
  }
}
print ok
