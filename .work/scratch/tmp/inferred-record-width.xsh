pure choose(flag) { if flag { {x: 1, y: 2} } else { {x: 1} } }
let out = choose(true)
print $out.x
