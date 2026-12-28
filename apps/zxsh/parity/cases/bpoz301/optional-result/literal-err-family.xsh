error Broken = Bad(message: Str)
proc choose(flag: Bool) -> Result[List[Any]]? {
  if flag { Err(Broken.Bad(message:"bad")) } else { null }
}
let failed: Result[List[Any]] = choose(true) ?? Ok([])
print ${failed is Err(_)}
