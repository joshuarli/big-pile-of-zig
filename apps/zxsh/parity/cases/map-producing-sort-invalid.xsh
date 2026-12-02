pure ordered(items: List[Float]) {
  items |> map { |item| item } |> sort
}
let result = ordered([1.0])
