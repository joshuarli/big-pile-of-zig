proc value_block_return_keeps_function_target() [] -> Int {
  let ignored = if true {
    return 7
  } else {
    4
  }
  ignored + 1
}

test test_value_blocks_preserve_lexical_control {
  assert value_block_return_keeps_function_target() == 7
  var visits = 0
  for number in [1, 2, 3] {
    let chosen = if number == 2 {
      continue
    } else {
      number
    }
    visits += chosen
  }

  assert visits == 4
}
