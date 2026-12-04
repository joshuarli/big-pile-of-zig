nominal type Package = {name: Str}
nominal type Release = {name: Str}
let release = Release("r")
print "unreached"
let item: Package = release
