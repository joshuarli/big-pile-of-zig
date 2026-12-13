error OuterError = Failed(message: Str)
error InnerError = Failed(message: Str)
let translated = Err(OuterError.Failed(message: "outer"), cause: InnerError.Failed(message: "line\u{0}\nforged\u{1b}[31m"))
translated?
