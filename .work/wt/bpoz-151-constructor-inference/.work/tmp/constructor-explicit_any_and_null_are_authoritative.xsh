test test_generic_constructor_explicit_any_and_null_are_authoritative { |ctx|
  let executed = test.expect(
    ctx,
    r"""type Box[T] = {value: T}
let dynamic: Box[Any] = Box(value: 7)
let nothing: Box[Null] = Box(value: null)
print ${dynamic.value.require(Int)?}
print ${nothing.value == null}
""",
    status: 0,
  )?
  assert executed.stdout == """7
true
"""
  let rejected = test.run_script(
    ctx,
    """type Box[T] = {value: T}
let raw: Any = 7
let unknown = Box(value: raw)
""",
  )?
  assert ! rejected.success, rejected.stderr
  assert "check.constructor-inference" in rejected.stderr
}

