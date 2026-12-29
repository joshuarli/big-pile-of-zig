type Watcher = proc(since: Str) [error] -> Result[Int, Error]
type Loose = {watch: Watcher?, offered: Map[Any]}
type Strict = {watch: Watcher, offered: Map[Any]}

pure strict(value: Strict) -> Int { value.offered.len() }

proc route(first: Loose) -> Int {
  var value = first
  if let watch = value.watch {
    value = Loose(watch: null, offered: {})
    return strict(value)
  }
  0
}

print f"{route(Loose(watch: null, offered: {}))}"
