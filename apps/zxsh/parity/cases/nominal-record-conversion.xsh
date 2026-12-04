nominal type Package = {name: Str}
const fixed: Package = Package("fixed")
let raw: Record = {name: "converted"}
let converted: Package = raw.require(Package)?
print $fixed.name $converted.name
