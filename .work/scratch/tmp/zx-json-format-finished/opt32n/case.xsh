pure present(rows: List[Int]?) -> Bool { rows != null }
proc probe() -> Unit {
  let missing = ["bad"]
  assert present(missing)
  assert !present(null)
}
probe()
