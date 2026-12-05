let name = "cd-scope-text"
fp"{name}".mkdir()?
let rel: RelPath = p"cd-scope-text"
cd (rel) { print ${fs.cwd()?.name()} }
cd (name) { print ${fs.cwd()?.name()} }
