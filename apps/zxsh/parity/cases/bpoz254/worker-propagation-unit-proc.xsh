pure parse(text: Str) -> Result[Int, Error] {
  text.parse_int()
}
proc work(prefix: Str) [error] {
  let results = [1, 2] |> par-map(jobs: 2) { |n|
    let v = parse(f"{prefix}{n}")?
    v * 2
  }
  print ${results.len()}
}
work("")
let caught = work("x") is Err(_)
print ${caught}
work("y")
