type Labeler = module { export pure label(value: Str, prefix: Str = "contract") -> Str }
p"helper.xsh".write("##! A module.\n## Render a label.\nexport pure label(value: Str, prefix: Str = \"child\") -> Str { prefix + \":\" + value }\n")
let loaded = module.load(p"helper.xsh")?.require(Labeler)?
print ${loaded.label(prefix: "named", value: "first")} ${loaded.label(value: "second")}
proc mark(text: Str) [io] -> Str { print $text; text }
print ${loaded.label(prefix: mark("one"), value: mark("two"))}
