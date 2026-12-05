proc main(target: Path, label, ...rest: List[Str]) {
  print ${target.display()} $label ${rest.join(",")}
}
