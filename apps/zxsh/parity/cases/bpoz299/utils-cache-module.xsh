type Source = module { export pure render() -> Str }
let file = p"cache-source.xsh"
file.write("##! First source.\n## Render text.\nexport pure render() -> Str { \"first\" }\n")
let first = module.load(file)?.require(Source)?
print utils.cache(first.render).require(Str)?
file.write("##! Second source.\n## Render text.\nexport pure render() -> Str { \"second\" }\n")
let second = module.load(file)?.require(Source)?
print utils.cache(second.render).require(Str)?
print utils.cache(first.render).require(Str)?
