let table: UnixTtyTable = unix.tty_table()
let pty = unix.open_pty()?
let before = unix.tty_attrs(pty.replica)?
let raw = unix.tty_mode(before, "raw")?
unix.set_tty_attrs({...raw, ispeed: 9600, ospeed: 19200}, pty.replica)?
let observed = unix.tty_attrs(pty.replica)?
let sane = unix.tty_mode(observed, "sane")?
print (json.encode(table)?)
print (json.encode(observed)?)
print (json.encode(sane)?)
unix.close_fd(pty.replica)?
unix.close_fd(pty.master)?
