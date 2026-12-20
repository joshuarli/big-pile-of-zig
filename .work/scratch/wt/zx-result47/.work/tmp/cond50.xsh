error Read = Missing | Invalid
pure missing() -> Read { .Missing("missing") }
pure invalid() -> Read { .Invalid("invalid") }
pure read(ok: Bool) -> Result[Int] {
  Err(if ok { missing() } else { invalid() })
}
let saved = read(true)
assert saved is Err(Read.Missing)
assert read(false) is Err(Read.Invalid)
if let Err(failure) = saved { assert failure.message == "missing" } else { assert false }
pure choose(take: Bool, labels: Set[Str]?) -> Set[Str] {
  let items = labels ?? set.from([])
  let picked = if take { items } else { set.from([]) }
  picked
}
assert choose(false, set.from(["a"])).is_empty()
assert choose(true, null).is_empty()
assert "a" in choose(true, set.from(["a"]))
