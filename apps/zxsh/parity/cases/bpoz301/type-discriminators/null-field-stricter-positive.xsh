type Watcher = proc(since: Str) [error] -> Result[Int, Error]
type Loose = {watch: Watcher?, offered: Map[Any]}
type Strict = {watch: Watcher, offered: Map[Any]}
proc tick(since: Str) -> Result[Int, Error] { Ok(7) }
pure strict(value: Strict) -> Int { value.offered.len() }
proc route(first: Loose) -> Int {
  if let watch = first.watch {
    return strict(Strict(watch: watch, offered: first.offered))
  }
  0
}
print f"{route(Loose(watch: tick, offered: {}))}"
