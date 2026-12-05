env ({PATH: "/usr/bin:/bin"}) {
  let dir: RelPath = "rel"
  env.PATH.append(dir)?
  print e"PATH"?
}
