pure first(value) {
  let ignored = [value] |> map { |item| return item }
  let wrong: Str = 42
  value
}
print first(7)
