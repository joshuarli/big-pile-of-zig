pure choose(ok: Bool) -> Result[Int] { try { assert ok; 3 } }
print ${choose(false) ?? 7}
