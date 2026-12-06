env ({PATH: "/one:/two"}) {
  let paths: Any = env.PATH
  print ${paths is EnvPathList} ${paths is List[Path]}
}
