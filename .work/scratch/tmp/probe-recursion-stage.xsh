proc descend(n: Int, depth: Int) -> Int {
  if n == depth { return n }
  let values = [n] |> map { |item|
    let next = item + 1
    descend(next, depth)
  }
  values[0]
}
let depth = args[0].parse_int()?
print ${descend(0, depth)}
