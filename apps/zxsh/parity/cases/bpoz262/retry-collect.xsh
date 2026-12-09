# Origin: tests/xsh/collect.xsh in Rust XSH 2c92eebef. A collect block
# inside a retry attempt owns its yields: they are not yields from the
# attempt, and each attempt builds a list of its own.
proc attempts_list() [time] -> Result[List[Int]] {
  var attempts = 0
  retry [0ms, 0ms] {
    attempts += 1
    let items = collect {
      yield attempts
      assert attempts >= 2
      yield attempts * 10
    }
    items
  }
}
let items = attempts_list()?
print items.len()
print items[0]
print items[1]
