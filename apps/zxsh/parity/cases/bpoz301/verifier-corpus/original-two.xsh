test test_untyped_empty_lists_compare_equal {
  let empty = [@[], @[]]
  assert empty == []
  assert [] == []
}

test test_fallback_over_an_error_constructor_takes_its_type_from_the_fallback {
  let direct = Err(error.failure(" direct ")) ?? { |failure|
    failure.message
  }
  assert direct.trim() == "direct"
}
