test test_default_parameters_keep_omitted_order_lazy_effects_and_cleanup { |ctx|
  let output = test.expect(
    ctx,
    r"""proc mark(name: Str) [io] { print $name }
proc value(name: Str, count: Int) [io, error] -> Int {
  defer mark("default cleanup")
  print $name
  count
}
proc choose(left = value("left", 1), right = value("right", 2)) [io, error] -> Int { left + right }
print ${choose()}
print ${choose(right: value("supplied", 9))}
print ${choose(8, 9)}
""",
    status: 0,
  )?
  assert output.stdout == """left
default cleanup
right
default cleanup
3
supplied
default cleanup
left
default cleanup
10
17
"""
}

