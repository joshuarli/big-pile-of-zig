type C = module { export pure add(value: Int) -> Int, export pure invert(value: Bool) -> Bool }
p"helper.xsh".write("##! Numeric module.\n## Increment.\nexport pure add(value: Int) -> Int { value + 1 }\n## Invert.\nexport pure invert(value: Bool) -> Bool { value == false }\n")
let m = module.load(p"helper.xsh")?.require(C)?
print ${m.add(-4)} ${m.invert(true)}
