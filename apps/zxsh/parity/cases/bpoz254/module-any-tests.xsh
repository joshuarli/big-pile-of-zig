let root = fs.tempdir()?
defer root.close()?
let file = fp"{root.host_path()?}/module.xsh"
file.write("##! A fixture.\n## The name.\nexport let name = \"borrowed\"\n")
let loaded: Any = module.load(file)?
print ${loaded is Map[Str, Any]} ${loaded is Record}
let items: List[Any] = [loaded, 1]
print ${items.len()}
