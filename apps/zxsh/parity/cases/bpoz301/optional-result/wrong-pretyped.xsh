proc wrong() -> Result[List[Any]]? {
  let concrete: Result[List[Int]] = Ok([4])
  concrete
}
let _ = wrong()
