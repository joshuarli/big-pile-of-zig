let root=process.script_path()?.parent
let loaded = module.load(fp"{root}/package.xsh")?
let value = loaded.prefix
