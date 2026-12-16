# 源
proc render(counts: Map[Int]) [error] -> List[Str] {
  var output: List[Str] = []
  for key in counts.keys() {
    let count = counts.get(key)?
    output += [f"{key}={count}"]
  }

  return output
}
