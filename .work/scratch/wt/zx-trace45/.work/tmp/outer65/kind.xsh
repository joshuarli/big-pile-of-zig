error OuterError = Failed(kind: Str, message: Str)
let v = Err(OuterError.Failed(kind: "custom", message: "oops"), cause: OuterError.Failed(kind: "other", message: "why"))
v?
