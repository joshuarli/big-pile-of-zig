proc mk_link() [error] -> Result[Unit, Error] { p"link".symlink(to: p"target") }
