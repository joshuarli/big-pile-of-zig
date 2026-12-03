error Overflow = Limit(item: Int)
let initial: Result[Int, Overflow] = Ok(0)
let total = [1, 2, 3] |> fold(initial) { |acc, item|
  match acc {
    Ok(sum) => if item == 2 { Err(Overflow.Limit(item)) } else { Ok(sum + item) }
    Err(previous) => Err(previous)
  }
}
match total {
  Err(Overflow.Limit {item: 2}) => print "stopped at two"
  else => print "unexpected"
}
