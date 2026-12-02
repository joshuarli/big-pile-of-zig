pure cycle(first, second) {
  var left = first; left = second
  var right = second; right = first
  {left, right}
}
let _ = cycle([1], ["wrong"])
