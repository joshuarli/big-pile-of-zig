nominal type Package = {name: Str}
var changed = Package("before")
print "unreached"
changed.name = "after"
