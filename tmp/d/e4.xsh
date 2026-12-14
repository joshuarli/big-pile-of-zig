proc f() -> Int {
  let s = {blobs: map.empty()}
  s.blobs.set("a", 1)
  s.blobs.len()
}
print ${f()}
