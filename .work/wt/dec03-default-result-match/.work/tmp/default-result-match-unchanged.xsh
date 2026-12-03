test test_default_parameters_keep_error_propagation_and_skip_later_defaults { |ctx|
  let output = test.expect(
    ctx,
    r"""proc mark(message: Str) [io] { print $message }
error DefaultError = invalid(message: Str)
proc failing() [io, error] -> Result[Int] {
  defer mark("cleanup")
  Err(DefaultError.invalid(message: "default failed"))
}
proc later() [io] -> Int { print "later"; 2 }
proc choose(value = failing()?, other = later()) [io, error] -> Result[Int] { Ok(value + other) }
let captured = try { choose()? }
print ${match captured { Ok(_) => false, Err(_) => true }}
print ${choose(8, 9)?}
""",
    status: 0,
  )?
  assert output.stdout == """cleanup
true
17
"""
}
