if let Err(e) = linux.chroot(p"/") { print "chroot ${e.message}" }
linux.chroot(p"/nonexistent")?
