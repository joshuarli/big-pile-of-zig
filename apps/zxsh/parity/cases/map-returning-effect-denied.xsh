proc pending(value) [] -> Result[Int] {
  [value] |> map { |item| error.fail("failed")?; return 13 }
  0
}
