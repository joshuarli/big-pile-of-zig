pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
let found = choose({inner: []}, {inner: [7]}, false)
print ${found.inner.len()}
