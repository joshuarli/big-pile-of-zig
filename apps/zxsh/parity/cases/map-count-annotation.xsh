pure pending(value) {
  let unused: Str = [value] |> map { |item| return item } |> count
  value
}
print pending(1)
