proc invoked() [process] -> Str { (process.script_path() ?? p"xsh").basename() }
proc host() [env] -> Unit {
  print ${env.get_or("PATH", "absent") ?? "invalid"}
  print ${env.get_or("ZXSH_GNU_MISSING_ENV", "fallback") ?? "invalid"}
  print ${env.get("ZXSH_GNU_MISSING_ENV") ?? "missing"}
  print ${env.get_or("", "fallback") ?? "bad-name"}
}
print ${invoked()}
print ${p"/".basename()} ${p"a/../".basename()} ${p"a/./".basename()}
host()
let invalid = b"dir/\xc0\x80" as Path
let truncated = b"dir/\xe2\x82" as Path
print ${invalid.basename()}
print ${truncated.basename()}
let operand = process.script_path()?
print ${operand.basename()}
print ${env.get("PATH")?}
