pure update(replacement: List[Any]) -> Unit {
  let base = {inner: {values: [1]}}
  let updated = {...base, inner.values: replacement}
}
