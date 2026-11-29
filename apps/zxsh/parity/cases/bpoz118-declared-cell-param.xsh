type Cell = Union[Int, Float, Str, Bytes]?
pure is_text(value: Cell) -> Bool {
  value != null and value is Str
}
print f"{is_text("text")}"
print f"{is_text(null)}"
