type Unchecked = {value: Any}
pure update(replacement: Unchecked) -> Unit {
  let base = {inner: {field: {value: 1}}}
  let updated = {...base, inner.field: replacement}
}
