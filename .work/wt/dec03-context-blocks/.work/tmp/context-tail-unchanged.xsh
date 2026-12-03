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

