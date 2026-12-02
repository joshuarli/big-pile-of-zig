type Config = {workers: Int}
pure maybe(row: Config?) -> Result[Int]? { row?.get("workers") }
pure from_result(row: Result[Config]) -> Result[Int] { row?.get("workers")? }
proc unavailable() [error] -> Result[Config] { fail "unavailable" }
assert maybe(null) == null
let known: Result[Int] = Ok(4)
assert maybe({workers: 4}) == known
assert from_result(Ok({workers: 4}))? == 4
assert from_result(unavailable()) is Err(_)
