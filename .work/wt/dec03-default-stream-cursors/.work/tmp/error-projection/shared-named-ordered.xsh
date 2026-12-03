pure choose(left, right, prefer: Bool) { if prefer { left } else { right } }
let found = choose(left: {inner: []}, right: {inner: [7]}, prefer: false)
print ${found.inner.len()}
