pure first(value) {
  let ignored: Str = [value] |> map { |item| return item }
  value
}
print first(7)
