proc parse(word: Str) [error] -> Int {
  word.parse_int()?
}
let rows = ["0", "wrong"] |> par-map(jobs: 2) { |word| parse(word) }
print rows[0]
