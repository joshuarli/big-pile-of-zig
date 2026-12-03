print "must not execute"
pure invalid(input: List[Int]) {
  var value: NonEmpty[Int] = [1]
  value = input
}
