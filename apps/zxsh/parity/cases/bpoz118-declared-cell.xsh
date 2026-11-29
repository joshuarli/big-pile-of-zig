type Cell = Union[Int, Float, Str, Bytes]?
let value: Cell = "text"
if value != null and value is Str { print f"{value}" }
