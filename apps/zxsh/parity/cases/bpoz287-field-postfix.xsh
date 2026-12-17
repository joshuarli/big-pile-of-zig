type OptionalRow = {value: Float?}
type ResultRow = {value: Result[Int]}

pure formatted(row: OptionalRow) -> Str? {
  row.value?.format(precision: 1)
}

pure doubled(row: ResultRow) -> Result[Int] {
  let value = row.value?
  Ok(value * 2)
}

print (formatted({value: 3.0}) ?? "none")
print (formatted({value: null}) ?? "none")
print (doubled({value: Ok(2)}) ?? -1)
print (doubled({value: Err(error.failure("bad"))}) ?? -1)
