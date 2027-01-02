pure info(p: Union[RelPath, Int]) -> Int {
  match p { n is Int => n, path is RelPath => path.display().byte_len() }
}
let rel: RelPath = "a"
print ${info(rel)}
