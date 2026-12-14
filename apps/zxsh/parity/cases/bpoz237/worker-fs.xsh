let rows = [1, 2] |> par-map(jobs: 2) { |number|
  let name = fp"file-{number}"
  name.write(f"{number}")?
  number
}
assert rows == [1, 2]
assert p"file-1".read_text()? == "1"
assert p"file-2".read_text()? == "2"
