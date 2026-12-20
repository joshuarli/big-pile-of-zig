proc descend(n: Int) -> Int {
  let values = [n] |> map { |item|
    let next = item + 1
    descend(next)
  }
  values[0]
}
print ${descend(0)}
