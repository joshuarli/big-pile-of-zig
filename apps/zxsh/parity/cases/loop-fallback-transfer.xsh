pure half(value: Int) -> Result[Int, Str] {
  if value % 2 == 0 { Ok(value / 2) } else { Err("odd") }
}
proc skip(items) [io, error] {
  for item in items {
    let value = half(item) ?? { |_|
      eprint "skipped"
      continue
    }
    print $value
  }
}
proc stop(items) [io, error] {
  for item in items {
    let value = half(item) ?? { |_|
      defer { eprint "stopped" }
      break
    }
    print $value
  }
}
skip([4, 3, 8])?
stop([4, 3, 8])?
