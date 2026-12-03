pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
let found = choose(right: {inner: [7]}, left: {inner: []}, prefer: false)
print ${found.inner.len()}
