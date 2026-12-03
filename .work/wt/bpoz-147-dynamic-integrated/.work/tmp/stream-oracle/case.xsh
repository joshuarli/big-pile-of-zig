type Labeler = module { export pure label(value: Str) -> Str }
stream rows() [fs, error] -> Stream[Str] {
  let m = module.load(p"helper.xsh")?.require(Labeler)?
  yield m.label("one")
  yield m.label("two")
}
p"helper.xsh".write("##! A module.\nlet prefix = \"child:\"\n## Label.\nexport pure label(value: Str) -> Str { prefix + value }\n")
for item in rows() { print $item }
