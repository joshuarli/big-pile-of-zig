proc pack() [error] {
  archive.create(p"x.tar", p".", [p"a"], .Tar)?
}
pack()
