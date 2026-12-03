error Stop = Bad(message: Str)
proc check_all(xs: List[Int]) [error] -> Result[List[Int]] {
  xs |> par-map(jobs: 4) { |x|
    return Err(Stop.Bad(message: "bad item")) when x == 2
    x
  }
}
let checked = check_all([1, 2, 3, 4])?
print $checked.len()
