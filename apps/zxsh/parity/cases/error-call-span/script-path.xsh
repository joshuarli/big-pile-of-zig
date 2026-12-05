proc script_name() -> Str {
  let r = process.script_path()
  r?.basename()
}
print (script_name())
