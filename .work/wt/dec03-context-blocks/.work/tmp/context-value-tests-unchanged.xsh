test test_ctx_value_and_named_ctx_bindings_remain_ordinary { |harness|
  assert ! harness.xsh_bin.display().is_empty()
  let value = ctx "compute" {
    42
  }
  assert value == 42
  {
    let ctx = {message: "ordinary"}
    assert ctx.message == "ordinary"
  }
  let handled = ctx "handled" {
    "local".parse_int() ?? { |_|
      7
    }
  }
  assert handled == 7
}

proc ctx_function_tail() [] -> Int {
  ctx "tail" {
    7
  }
}

pure ctx_inferred_tail() {
  ctx "inferred" {
    9
  }
}

test test_ctx_function_tail_and_inference_keep_consumed_values {
  let inferred = ctx_inferred_tail()
  assert inferred == 9
  assert ctx_function_tail() == 7
}

