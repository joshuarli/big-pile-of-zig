stream bad() [error] -> Stream[Int] { yield "bad".parse_int()? }
proc count() [error] -> Result[Int] {
  let items = bad() |> collect()
  Ok(items.len())
}
assert count() is Err(_)
