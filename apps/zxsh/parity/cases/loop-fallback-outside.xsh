pure half(value: Int) -> Result[Int, Str] { Ok(value) }
proc outside(item) [process, error] {
  let halved = half(item) ?? { |_|
    continue
  }
  print $halved
}
