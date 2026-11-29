type Cell = Union[Int, Float, Str, Bytes]?
if true {
  let value: Cell = "text"
  if value != null and value is Str { print f"{value}" }
}
