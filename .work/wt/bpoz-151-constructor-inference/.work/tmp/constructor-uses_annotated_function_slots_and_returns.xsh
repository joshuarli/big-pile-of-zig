test test_generic_constructor_uses_annotated_function_slots_and_returns { |ctx|
  let executed = test.expect(
    ctx,
    r"""type Marker[T] = {name: Str}
type Observation[T] = {value: T?}
pure use_marker(value: Marker[Int]) -> Str {
  value.name
}
pure absent() -> Observation[Int] {
  Observation(value: null)
}
pure marker() -> Marker[Int] {
  return Marker(name: "return")
}
pure result_marker() -> Result[Marker[Int]] {
  Ok(Marker(name: "result"))
}
print (use_marker(Marker(name: "slot")))
print ${absent().value ?? 7}
print (marker().name)
print (result_marker()?.name)
""",
    status: 0,
  )?
  assert executed.stdout == """slot
7
return
result
"""
}

