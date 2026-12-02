pure pending(value) -> Int {
  let unused = [value] |> map { |item| return 1 } |> take(0)
  0
}
