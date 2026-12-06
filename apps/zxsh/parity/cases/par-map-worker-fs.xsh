let paths = [1, 2, 3, 4] |> par-map(jobs: 3) { |n|
  let file = fp"item-{n}.txt"
  file.write(f"value {n}\n")?
  file
}
print $paths.len()
let texts = paths |> par-map(jobs: 2) { |file| file.read_text()? }
print $texts.len()
print ${texts[3]}
assert p"item-2.txt".exists()?
