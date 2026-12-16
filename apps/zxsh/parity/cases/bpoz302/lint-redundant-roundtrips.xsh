proc work(root: Path, name: Str, count: Int, ratio: Float) [error] {
  let same_path = fp"{root}"
  let same_name = f"{name}"
  let same_count = f"{count}".parse_int()?
  let same_ratio = f"{ratio}".parse_float()?
  print ${same_path} ${same_name} ${same_count} ${same_ratio}
}
