pure derive(loc) { loc.parent() }
let relative: RelPath = p"file"
let taken: RelPath = derive(relative)
let normalized: RelPath = relative.normalize()
print f"parent<{taken.display()}> normalized<{normalized.display()}>"
