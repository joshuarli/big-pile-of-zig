proc main() {
  let xs = [1, 2, 3]
  let joined = xs |> map { |id| f"{id}" }.join(",")
  let count = xs |> where { |id| id > 1 }.len()
  let words = ["a", "b"] |> map .upper() |> collect()
  print f"{joined} {count} {words.join("-")}"
}
