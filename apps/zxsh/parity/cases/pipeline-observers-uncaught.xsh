error Refusal = Rejected(message: Str)
proc reject(value: Int) -> Result[Unit, Refusal] {
  Err(Refusal.Rejected(message: f"rejected {value}"))
}
proc consume() -> Result[Unit] { [1] |> each(reject) }
consume()?
