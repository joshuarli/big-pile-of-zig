let lowest = 0 - 9223372036854775807 - 1
let failed = try {
  defer { print "cleanup" }
  ["a", "b", "c"] |> repeat(9223372036854775807)
}
assert failed is Err(is HostIo)
if let Err(error) = failed { assert error.errno == 12 }
let second = try { [] |> range(lowest, 9223372036854775807) }
assert second is Err(is HostIo)
if let Err(error) = second { assert error.errno == 12 }
let ok = try { [] |> range(4, 1) }
assert ok? == [4,3,2]
let small = try { [1,2] |> repeat(2) }
assert small? == [1,2,1,2]
let zero = try { [1,2] |> repeat(-2) }
assert zero? == []
print "done"
