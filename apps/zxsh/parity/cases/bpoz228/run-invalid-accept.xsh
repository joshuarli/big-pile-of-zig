proc too_many(codes: List[Int]) -> Result[Unit] {
  run --accept=codes true
  Ok()
}
print (too_many([0, 0]) is Err(_))
