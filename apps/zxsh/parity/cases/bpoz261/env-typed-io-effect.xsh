proc through_io() [io] -> Path {
  without env { env.Path.XSH_TR_IO ?? p"/" }
}
env ({XSH_TR_IO: "/io"}) {
  print (through_io())
}
