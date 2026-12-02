pure ordered(item) {
  [item] |> map { |element| element } |> sort
}
let result = ordered(1.0)
