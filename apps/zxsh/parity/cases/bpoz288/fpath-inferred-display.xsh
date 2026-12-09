let root = fs.tempdir()?.host_path()?
proc make(count: Int) [fs, error, io] {
  var made = []
  for n in [1, 2, 3, 4] {
    let name = f"{root}/piece{n}"
    if n > count {
      for done in made {
        print fp"{done}".exists()?
        fp"{done}".remove()
        print fp"{done}".exists()?
      }
      return
    }
    fp"{name}".write("x")
    made += [name]
  }
}
make(2)
