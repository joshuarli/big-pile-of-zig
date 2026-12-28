pure unrelated() -> Int { 1 }
proc step() -> Result[Unit] { }
proc work(flag: Bool, again: Bool) -> Result[Unit] {
  if flag { Ok() } else if again { step() } else { step()?; return }
}
work(false, false)
