var buckets: List[List[Int]] = [[-1], []]
let original = buckets
let first = buckets[0]
for i in range(10240) {
  buckets[i % 2] += [i]
}
assert original == [[-1], []]
assert first == [-1]
assert buckets[0].len() == 5121
assert buckets[1].len() == 5120
assert buckets[0][5120] == 10238
assert buckets[1][5119] == 10239
let odds = buckets[1]
buckets[1] += buckets[1]
assert odds.len() == 5120
assert buckets[1] == odds + odds
