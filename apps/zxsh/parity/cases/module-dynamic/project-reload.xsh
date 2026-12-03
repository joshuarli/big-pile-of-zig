type Labeler = module { export pure label(value: Str = "contract") -> Str }
p"helper.xsh".write("##! A module.\nlet prefix = \"old:\"\npure default_value() -> Str { prefix }\n## Label.\nexport pure label(value: Str = default_value()) -> Str { prefix + value }\n")
let first = module.load(p"helper.xsh")?.require(Labeler)?
let before = first.get("label")?
p"helper.xsh".write("##! A module.\nlet prefix = \"new:\"\npure default_value() -> Str { prefix }\n## Label.\nexport pure label(value: Str = default_value()) -> Str { prefix + value }\n")
let second = module.load(p"helper.xsh")?.require(Labeler)?
let after = second.get("label")?
print ${before()} ${after()} ${before(value: "explicit")}
print ${before == after}
