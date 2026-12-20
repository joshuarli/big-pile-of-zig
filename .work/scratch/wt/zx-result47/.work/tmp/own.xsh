error Pull = Late
pure fail_item() -> Result[Int, Pull] { Err(.Late("later")) }
stream rows() [error] -> Stream[Int] { yield 1; yield fail_item()? }
proc total() [error] -> Result[Int] {
  let items = rows() |> collect()
  Ok(items.len())
}
let saved = total()
assert saved is Err(Pull.Late)
if let Err(problem) = saved { assert problem.message == "later" } else { assert false }
