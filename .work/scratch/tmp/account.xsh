type Entry = {name: Str, password: Str, uid: Int, gid: Int, gecos: Str, home: Path, shell: Str}
proc select(user: Entry) [fs, process, error, env, io] -> Result[Int] {
  applet.su_session(user, false, false, null, "", [])?
}
type Group = {gid: Int, members: List[Str], name: Str, password: Str}
proc apply(group: Group) [fs, error] { fs.chgrp(p"missing", group) }
