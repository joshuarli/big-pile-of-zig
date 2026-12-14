pure classify(item: Int) -> Result[Int] {
  if item >= 2 { Err("stop " + item.to_str()) } else { Ok(item) }
}
proc run() -> Result[List[Int]] {
  let values = [1, 2, 3] |> par-map(jobs: 2) { |item| classify(item)? }
  Ok(values)
}
match run() {
  Ok(_) => print "ok"
  Err(e) => print ${e.message}
}
