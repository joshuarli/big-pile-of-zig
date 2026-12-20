let caller = fs.cwd()?
p"sub".mkdir()?
cd (p"sub") {
  let paths = [1, 2] |> par-map(jobs: 2) { |item| fs.cwd()? } |> collect()
  assert paths.len() == 2
  for path in paths { assert path == fp"{caller}/sub" }
}
assert fs.cwd()? == caller
