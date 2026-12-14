use kinds as left
use kinds_copy as right
pure depth(kind: left.Kind) -> Int {
  match kind {
    right.Tree(_) => 1,
    else => 0,
  }
}
print ok
