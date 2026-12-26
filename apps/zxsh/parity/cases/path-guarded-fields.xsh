# `?.` reads the fields of an optional, a fallible and a plain Path.
print f"{process.script_path()?.name} {process.script_path()?.ext}"
proc name(path: Result[Path, Error]) [error] -> Result[Str, Error] { path?.name }
pure label(path: Path?) -> Str { path?.name ?? "none" }
print f"{label(p"/a/b.c")} {label(null)}"
let some: Path? = p"/a/b.c"
print f"{some?.parent ?? p"none"} {some?.parent?.name ?? "none"} {some?.ext ?? "none"}"
print f"{name(Ok(p"x/y")) ?? "failed"} {name(Err(error.failure("no path"))) is Err(_)}"
let plain = p"/a/b.c"
print f"{plain?.name} {plain?.parent}"
print f"{name(Err(error.failure("no path")))?}"
