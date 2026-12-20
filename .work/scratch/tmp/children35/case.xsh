let children = fs.children(p"entries", ordered: false)?
p"entries".rename(to: p"gone")
for entry in children { print $entry.name }
assert fs.children(p"entries") is Err(_)
for entry in fs.children(p"gone")? { print $entry.name }
