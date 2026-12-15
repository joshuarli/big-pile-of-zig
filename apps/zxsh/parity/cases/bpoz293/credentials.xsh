let me = unix.id()?
proc show(label: Str, result: Result[Unit]) [io] {
  match result {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message} {failure.errno ?? -1}"
  }
}
show("uid negative", unix.set_uid(-1))
show("uid sentinel", unix.set_uid(4294967295))
show("uid root", unix.set_uid(0))
show("uid same", unix.set_uid(me.uid))
show("gid negative", unix.set_gid(-1))
show("gid root", unix.set_gid(0))
show("gid same", unix.set_gid(me.gid))
show("groups invalid", unix.set_groups([-1]))
show("groups sentinel", unix.set_groups([4294967295]))
show("groups empty", unix.set_groups([]))
show("resuid invalid", unix.set_resuid(real: 4294967295, effective: null, saved: null))
show("resuid null", unix.set_resuid(real: null, effective: null, saved: null))
show("resuid same", unix.set_resuid(real: me.uid, effective: me.euid, saved: me.euid))
show("resgid invalid", unix.set_resgid(real: null, effective: -1, saved: null))
show("resgid same", unix.set_resgid(real: me.gid, effective: me.egid, saved: me.egid))
show("credentials uid", unix.set_credentials(uid: -1, gid: me.gid, groups: []))
show("credentials gid", unix.set_credentials(uid: me.uid, gid: 4294967295, groups: []))
show("credentials groups", unix.set_credentials(uid: me.uid, gid: me.gid, groups: [-1]))
show("credentials same", unix.set_credentials(uid: me.uid, gid: me.gid, groups: me.supplementary))
print ${unix.id()? == me}
test.error_kind(unix.set_uid(-1), "unix-set-uid")?
test.error_kind(unix.set_uid(0), "unix-set-uid")?
test.error_kind(unix.set_gid(0), "unix-set-gid")?
test.error_kind(unix.set_groups([-1]), "unix-set-groups")?
test.error_kind(unix.set_groups([]), "unix-set-groups")?
test.error_kind(unix.set_resuid(real: -1, effective: null, saved: null), "unix-set-resuid")?
if system.uname()?.sysname == "Linux" {
  unix.set_resuid(real: null, effective: null, saved: null)?
  unix.set_resgid(real: null, effective: null, saved: null)?
} else {
  test.error_kind(unix.set_resuid(real: null, effective: null, saved: null), "unsupported-platform")?
}
test.error_kind(unix.set_resgid(real: null, effective: null, saved: -1), "unix-set-resgid")?
test.error_kind(unix.set_credentials(uid: -1, gid: 0, groups: []), "unix-set-credentials")?
test.error_kind(unix.set_credentials(uid: me.uid, gid: me.gid, groups: []), "unix-set-credentials")?
