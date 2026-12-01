type Labeler = module { export pure label(value: Str) -> Str }
proc read_label() [fs, error] -> Result[Str] {
  let m = module.load(p"helper.xsh")?.require(Labeler)?
  m.label("ignored")
}
p"helper.xsh".write("##! A module.\nlet prefix = \"first child value\"\n## Label.\nexport pure label(value: Str) -> Str { prefix }\n")
let first = read_label()?
p"helper.xsh".write("##! A module.\n## Label.\nexport pure label(value: Str) -> Str { \"replacement\" }\n")
let second = read_label()?
print $first $second
