pure port(raw: Int) -> Result[Int] {
  guard raw > 0 else fail f"port {raw} is not positive"
  Ok(raw)
}
