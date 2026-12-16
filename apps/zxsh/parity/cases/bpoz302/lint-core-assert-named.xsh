proc compare(actual: List[UInt]) { test.ne(right: [3, 20], left: actual)? }
proc scalar(actual: Int) { test.ne(right: 3, left: actual)? }
compare([3, 20])
scalar(4)
