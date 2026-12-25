# A job that a later one's failure overtakes in an expression ends it, so the stage reports the earlier job.
let long = "ab".repeat(100000)
let results = [1, 2] |> par-map(jobs: 2) { |n|
  assert long.repeat(20 * (2 - n)).upper().byte_len() < 0, f"job {n}"
  n
}
print $results.len()
