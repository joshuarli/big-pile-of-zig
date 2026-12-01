pure update(value: Record) -> Unit {
  let base = {a: {b: {c: 1}}}
  let result = {...base, a.b: value}
}
