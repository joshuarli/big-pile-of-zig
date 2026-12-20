stream rows() [error] -> Stream[Int] {
  ctx "phase" {
    yield 1
    let parsed = "bad".parse_int()?
    yield parsed
  }
}
rows() |> each { |n| let _ = n }
