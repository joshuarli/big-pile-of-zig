test test_parametric_records_reject_invalid_parameters_and_expanding_types { |ctx|
  for source in [
    """type Box[T, T] = {value: T}
""",
    """type Box[Int] = {value: Int}
""",
    """type Box[T] = {value: Missing}
""",
    """type Box[T] = {value: T}
type Bad = Box
""",
    """type Box[T] = {value: T}
type Bad = Box[Int, Str]
""",
    """type Bad = Int[Str]
""",
    """type Box[T] = {value: Box[List[T]]}
""",
    """type Box[T] = {value: T}
type Bad[T] = Bad[List[T]]
""",
  ] {
    let rejected = test.run_script(ctx, source)?
    {
      let assertion_condition = ! rejected.success
      let assertion_message = rejected.stderr
      assert assertion_condition, assertion_message
    }
    assert "check." in rejected.stderr
  }

  let generic_enum = test.run_script(
    ctx,
    """enum Variant[T] { First, Second }
""",
  )?
  {
    let assertion_condition = ! generic_enum.success
    let assertion_message = generic_enum.stderr
    assert assertion_condition, assertion_message
  }
  assert "parse." in generic_enum.stderr
}

