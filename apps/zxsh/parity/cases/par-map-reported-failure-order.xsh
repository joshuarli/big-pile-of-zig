error ItemError = Stop(message: Str)
pure checked(item: Int) -> Result[Int, ItemError] {
  if item == 0 { item } else { Err(ItemError.Stop(f"failure {item}")) }
}

# One worker: only the first failing input may report. With two workers,
# either failure can reach its callback's exit before it sees cancellation.
for round in range(8) {
  let serial: Result[List[Int], Error] = try { [0, 1, 2] |> par-map(jobs: 1) { |item| checked(item)? } }
  if let Err(failure) = serial { assert failure.message == "failure 1" } else { assert false }
  let parallel: Result[List[Int], Error] = try { [0, 1, 2] |> par-map(jobs: 2) { |item| checked(item)? } }
  if let Err(failure) = parallel { assert failure.message == "failure 1" or failure.message == "failure 2" } else { assert false }
}
