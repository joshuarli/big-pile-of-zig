pure present(rows: List[Any]?) -> Bool { rows != null }
proc probe() -> Unit {
  let missing = []
  assert present(missing)
  assert !present(null)
}
probe()
