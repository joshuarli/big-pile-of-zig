# `for index, item in source` numbers each item from zero.
var total = 0
for i, value in [5, 6, 7] {
  total += i * value
}
print $total

type Entry = {name: Str, size: Int}
const entries: List[Entry] = [{name: "a", size: 1}, {name: "b", size: 2}]
for i, {name, size} in entries {
  print $i $name $size
}

for i, row in [[1, 2], [3]] {
  for j, cell in row {
    print f"{i}.{j}={cell}"
  }
}

for i, _ in ["x", "y"] {
  print $i
}

for index, n in [0, 1, 2, 3, 4, 5, 6, 7, 8] |> where . % 2 == 0 |> where . > 0 {
  continue when index == 0
  break when index == 3
  print f"{index}:{n}"
}

var items = ["a", "b"]
for i, item in items {
  items += [item + "!"]
  print f"{i}{item}"
}
print (items.len())

stream numbers() [io] -> Stream[Int] {
  print "produce 5"
  yield 5
  print "produce 6"
  yield 6
  print "produce 7"
  yield 7
}

for i, n in numbers() {
  print $i $n
  break when i == 1
}
