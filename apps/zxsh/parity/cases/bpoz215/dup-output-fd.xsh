let original = unix.open_fd(p"/dev/null")?
unix.dup_fd(1, original)?
let target = unix.open_fd(p"/dev/null")?
unix.redirect_fd(target, p"output", write: true)?
io.write_stdout("before\n")?
unix.dup_fd(target, 1)?
io.write_stdout("redirected\n")?
unix.dup_fd(original, 1)?
unix.close_fd(target)?
unix.close_fd(original)?
assert p"output".read_text()? == "redirected\n"
assert unix.dup_fd(-1, 1) is Err(_)
print "after"
