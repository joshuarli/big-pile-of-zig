tempdir base {
  let blocked = fp"{base}/no-x"
  fp"{blocked}/y".mkdir(parents: true)?
  run "chmod" "600" $blocked
  let root = fs.open_root(base)?
  let listing = root.children(p"no-x", ordered: true)?
  print "${listing.enumeration_succeeded} ${listing.state} ${listing.children.len()}"
  run "chmod" "700" $blocked
}
