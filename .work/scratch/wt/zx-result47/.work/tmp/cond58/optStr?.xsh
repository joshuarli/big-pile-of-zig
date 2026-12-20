pure make() -> Result[Bool, Str] { Err("bad") }
pure out() -> Result[Int, Str?] { Ok(0) }
pure test_fn() {
  if make() { return out() }
  out()
}
print $\{test_fn() is Err(_)\}
