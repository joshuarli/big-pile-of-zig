let root = fs.tempdir()?
defer root.close()?
let file = fp"{root.host_path()?}/module.xsh"
file.write("##! A fixture.\n## The name.\nexport let name = \"borrowed\"\n")
let loaded: Any = module.load(file)?
let name = loaded.require(Str)
print ${name is Err(_)}
