let pkg = {name: "demo", version: "1", release: "2"}
let {name,version,..}=pkg
let jobs=env.Str.JOBS??"1"
print $pkg.name "$pkg.name"
