let s = "a".require(RelPath)
if let Err(e) = s { print $e.message }
let a = p"/a".require(RelPath)
if let Err(e) = a { print $e.message }
let up = p"../a".require(RelPath)
if let Err(e) = up { print $e.message }
let ok = p"a/b".require(RelPath)?
print $ok
let r = 3.require(RelPath)?
print "unreached"
