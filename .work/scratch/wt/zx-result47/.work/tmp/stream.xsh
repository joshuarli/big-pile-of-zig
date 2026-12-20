error Pull = Late

pure late_item() -> Result[Int, Pull] {
  Err(.Late("late item"))
}

stream late_items() [error] -> Stream[Int] {
  yield 1
  yield late_item()?
}

proc collected_items() [error] -> Result[Int, Error] {
  let items = late_items() |> collect()
  Ok(items.len())
}

proc looped_items() [error] -> Result[Int, Error] {
  var total = 0
  for item in late_items() {
    total += item
  }
  Ok(total)
}

proc comprehended_items() [error] -> Result[Int, Error] {
  let items = [item * 2 for item in late_items()]
  Ok(items.len())
}

proc counted_lines(location: Path) [fs, error] -> Result[Int, Error] {
  var count = 0
  for _ in location.lines()? {
    count += 1
  }
  Ok(count)
}

proc matched_lines(location: Path) [fs, error] -> Result[Int, Error] {
  var count = 0
  for line in location.lines()? {
    if let [_, _] = rx"^(a\w+)$".captures(line) {
      count += 1
    }
  }
  Ok(count)
}

proc streamed_rows() [process, error] -> Result[Int, Error] {
  let rows = run.stream --text sh -c "echo row; exit 4" |> collect()
  Ok(rows.len())
}

test test_stream_pull_failures_return_err_from_the_pulling_result_function { |ctx|
