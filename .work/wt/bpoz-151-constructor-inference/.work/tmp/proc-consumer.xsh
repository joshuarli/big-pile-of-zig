test test_default_parameters_static_alias_keeps_effectful_defaults_once_and_named_slots { |ctx|
  let output = test.expect(
    ctx,
    r"""proc default_value(label: Str, value: Int) [io] -> Int { print $label; value }
proc combine(left = default_value("left default", 1), right = default_value("right default", 2)) [io] -> Int { left + right }
let shared = combine
let named = shared
let omitted: Int = named()
print $omitted
print ${named(right: default_value("supplied", 8))}
print ${shared(left: 9, right: 10)}
print ${named.call(left: 9)}
""",
    status: 0,
  )?
  assert output.stdout == """left default
right default
3
supplied
left default
9
19
right default
11
"""
}

