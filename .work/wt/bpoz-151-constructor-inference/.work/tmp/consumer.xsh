test test_default_parameters_keep_generic_constructor_grounding_in_the_default { |ctx|
  let output = test.expect(
    ctx,
    r"""type Envelope[T] = {value: T}
type IntEnvelope = Envelope[Int]
pure explicit(box = IntEnvelope(value: 4)) -> Int { box.value }
pure inferred(box = Envelope(value: 5)) -> Int { box.value }
print ${explicit()} ${inferred()}
""",
    status: 0,
  )?
  assert output.stdout == """4 5
"""
  let rejected = test.run_script(
    ctx,
    r"""type Phantom[T] = {label: Str}
pure unresolved(box = Phantom(label: "empty")) -> Str { box.label }
print ${unresolved()}
""",
  )?
  assert ! rejected.success, rejected.stdout
}

