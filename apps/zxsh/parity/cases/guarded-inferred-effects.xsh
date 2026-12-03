proc observe() [env, error] -> Result[Unit, Error] { let _ = env.get_or("TEST_GUARD", "")?; Ok() }
proc guarded(marker, value: Int = 0) -> Result[Unit, Error] { if marker != null { let _ = observe()? }; Ok() }
proc absent() [] -> Result[Unit, Error] { guarded(null, 0) }
proc named() [] -> Result[Unit, Error] { guarded(value: 0, marker: null) }
proc variable() [] -> Result[Unit, Error] { let marker = null; guarded(marker) }
proc wrapper(marker) -> Result[Unit, Error] { let _ = guarded(null); if marker != null { let _ = observe()? }; Ok() }
proc nested() [] -> Result[Unit, Error] { wrapper(null) }
proc twice(first, second) -> Result[Unit, Error] { if first != null { if second != null { let _ = observe()? } }; Ok() }
proc first_null() [] -> Result[Unit, Error] { twice(null, true) }
proc second_null() [] -> Result[Unit, Error] { twice(true, null) }
proc reverse(marker) -> Result[Unit, Error] { if marker == null { Ok() } else { observe() } }
proc reverse_null() [] -> Result[Unit, Error] { reverse(null) }
print "checked"
