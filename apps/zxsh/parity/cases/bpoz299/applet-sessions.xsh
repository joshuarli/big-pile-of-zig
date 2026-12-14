let current = user.current()?
let who = {name: current.name, uid: current.uid, gid: current.gid, home: p"/", shell: "/usr/bin/false"}
print (applet.login_session(who, false, "test-peer")?)
print (applet.sulogin_session(who)?)
let command = "printf '%s:%s:%s\\n' \"$HOME\" \"$SHELL\" \"$0\"; exit 7"
print (applet.su_session(who, login: true, preserve_env: false, shell: p"/bin/sh", command: command, extra_args: ["fixture"]) ?)
let absent = {name: current.name, uid: current.uid, gid: current.gid, home: p"/", shell: "/no-such-bpoz299-shell"}
if let Err(failure) = applet.login_session(absent, false, "") { print (failure.errno ?? 0) }
