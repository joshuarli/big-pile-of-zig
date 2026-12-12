let values = [7].require(NonEmpty[Int])?
match values {
  [_, ..rest] => {
    let tail: List[Int] = rest
    print ${tail.len()}
  }
  else => print "empty"
}
