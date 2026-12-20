use kinds as k
let value = k.Tree(3)
let c: archive.Compression = .Gzip
match c { archive.Compression.Nope => print "no"
 else => print "other" }
