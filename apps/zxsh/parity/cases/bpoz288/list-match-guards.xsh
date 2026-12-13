pure classify(pair: List[Int]) -> Str {
  match pair {
    [0, _] => "zero",
    [left, right] if left == right => "same",
    [first, ..rest] if rest.len() > 1 => f"{first}:{rest.len()}",
    else => "other",
  }
}
print ${classify([1, 2])}
print ${classify([3, 3])}
print ${classify([0, 9])}
print ${classify([4, 5, 6])}
print ${classify([])}
match [7, 8] {
  [7, last] if last > 0 => print $last
  else => print "miss"
}
