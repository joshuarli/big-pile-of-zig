
proc typed(flag: Bool) -> Result[List[Int]]? {
  if flag { Ok([7]) } else { null }
}
print ${typed(false) == null}
