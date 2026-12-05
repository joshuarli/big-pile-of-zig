use kinds as left
use kinds_copy as right
pure depth(kind: left.Kind) -> Int {
  match kind {
    left.File => 0,
    right.Tree(value) => value,
  }
}
print ok
