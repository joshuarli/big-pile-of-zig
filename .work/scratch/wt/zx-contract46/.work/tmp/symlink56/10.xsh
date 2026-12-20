proc mk_link() [fs] -> Result[Unit, Error] { p"link".symlink(to: p"target") }
