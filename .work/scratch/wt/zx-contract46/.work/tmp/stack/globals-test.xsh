type Leaf = module { export let version: Int }
type Api = module { export pure get() -> Int, export proc again() [fs, error] -> Result[Int, Error] }
p"leaf.xsh".write("##! A leaf.\n## Version.\nexport let version = 1\n")?
let first = module.load(p"globals.xsh")?.require(Api)?
print first.get()
p"leaf.xsh".write("##! A leaf.\n## Version.\nexport let version = 2\n")?
print first.again()?
print module.load(p"leaf.xsh")?.require(Leaf)?.version
print first.get()
