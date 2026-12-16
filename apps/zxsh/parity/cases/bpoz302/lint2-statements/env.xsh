let home = e"HOME"?
let login = e"USER" ?? "nobody"
let named = e"SHELL" ?? "sh"
let nested = f"{e"TERM" ?? "dumb"}"
let dashed = env.get("NOT-AN-IDENT") ?? ""
let key = "HOME"
let computed = env.get(key) ?? ""
let fallback = env.get_or("HOME", "/")?
let dir = env.Path.HOME ?? p"/"
print $home $login $named $nested $dashed $computed $fallback $dir
