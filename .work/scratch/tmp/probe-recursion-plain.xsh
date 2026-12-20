proc descend(n: Int, depth: Int) -> Int {
  if n == depth { return n }
  descend(n + 1, depth)
}
let depth = args[0].parse_int()?
print ${descend(0, depth)}
