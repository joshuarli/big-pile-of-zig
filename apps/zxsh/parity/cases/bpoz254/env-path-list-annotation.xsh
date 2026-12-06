env ({PATH: "/one:/two"}) {
  let typed: EnvPathList = env.PATH
  typed.prepend(p"/zero")
  let items: List[Any] = [env.PATH]
  print ${items[0] is EnvPathList} ${items[0] is List[Path]}
  let paths: Any = env.PATH
  print ${paths is EnvPathList} ${paths is List[Path]}
}
