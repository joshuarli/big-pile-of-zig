let base = fs.tempdir()?.host_path()?
var default_outcome = "accepted"
match archive.extract(p"inputs/policy.tar", fp"{base}/default", .Tar) {
  Ok(_) => default_outcome = "accepted"
  Err(.Unsafe {..}) => default_outcome = "unsafe"
  Err(_) => default_outcome = "other-error"
}
var refused = "accepted"
match archive.extract(p"inputs/policy.tar", fp"{base}/refused", .Tar, links: .Refuse) {
  Ok(_) => refused = "accepted"
  Err(.Unsafe {..}) => refused = "unsafe"
  Err(_) => refused = "other-error"
}
archive.extract(p"inputs/policy.tar", fp"{base}/verbatim", .Tar, links: .Verbatim)
let up = fp"{base}/verbatim/dir/up".readlink()?.display()
let absolute = fp"{base}/verbatim/dir/absolute".readlink()?.display()
let observed = f"{default_outcome}|{refused}|{up}|{absolute}"
p"effects/observed.txt".write(observed)
print $observed
