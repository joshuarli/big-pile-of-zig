type Entry = {name: Str, values: Map[Str, Int]}
type Argv = NonEmpty[Str]
type Scale = pure(n: Int) -> Int
type Holder = {callback: Scale}
enum Mode: Str { Fast = "fast", Slow = "slow" }

pure double(n: Int) -> Int { n * 2 }

proc main() {
  let entry = try { Entry(name: "a", values: {a: 1}) }
  match entry {
    Ok(value) => { assert value.name == "a" and value.values["a"] == 1 }
    Err(_) => { assert false }
  }
  let argv: Argv = ["git", "status"]
  let checked = try { argv }
  match checked {
    Ok(value) => { assert value.first() == "git" and value.last() == "status" }
    Err(_) => { assert false }
  }
  let mode: Result[Mode] = try { .Fast }
  match mode {
    Ok(value) => { assert value == .Fast }
    Err(_) => { assert false }
  }
  let holder = Holder(callback: double)
  let callback = try { holder.callback }
  match callback {
    Ok(scale) => { assert scale(4) == 8 }
    Err(_) => { assert false }
  }
  let empty = try { null }
  match empty {
    Ok(value) => { assert value == null }
    Err(_) => { assert false }
  }
  let dir = try { fs.tempdir()? }
  match dir {
    Ok(handle) => { assert (handle.host_path() ?? p"") != p"" }
    Err(_) => { assert false }
  }
  let failed: Result[Entry] = try {
    assert false, "expected"
    Entry(name: "b", values: {a: 2})
  }
  match failed {
    Ok(_) => { assert false }
    Err(_) => { assert true }
  }
  print "ok"
}
