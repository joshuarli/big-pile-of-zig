use kinds as left
use kinds_copy as right
pure depth(kind: left.Kind) -> Int {
  match kind {
    left.File | left.Binary => return 0
    right.Tree(value) => return value + "x"
  }
}
print ok
