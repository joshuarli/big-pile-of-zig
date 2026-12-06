type Holder = {p: EnvPathList}
env ({PATH: "/one:/two"}) {
  let paths: Any = env.PATH
  if let Err(m) = paths.require(EnvPathList) { print $m.message }
  let records: Any = [{p: env.PATH}]
  print ${records is List[Holder]}
}
