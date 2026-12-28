error Broken = Bad(message: Str)
proc choose(flag: Int) -> Result[List[Any], Broken]? {
  match flag { 0 => null, 1 => Ok([19]), else => Err(Broken.Bad(message:"bad")) }
}
let present: Result[List[Any], Broken] = choose(1) ?? Ok([])
print ${present is Ok(_)}
let failed: Result[List[Any], Broken] = choose(2) ?? Ok([])
print ${failed is Err(_)}
print ${choose(0) == null}
