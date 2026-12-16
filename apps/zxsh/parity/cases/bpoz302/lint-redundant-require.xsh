type Row = {name: Str}

proc work(row: Row, raw: Any) [error] -> Result[Row] {
  let same_row = row.require(Row)?
  let checked_row = raw.require(Row)?
  let _ = checked_row
  Ok(same_row)
}

proc from_return(n: Int) [error] -> Result[Int] {
  return n.require(Int)
}

proc from_tail(n: Int) [error] -> Result[Int] {
  n.require(Int)
}
