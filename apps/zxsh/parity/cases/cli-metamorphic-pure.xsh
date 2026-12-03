pure parse(args: List[Str]) -> Result[Bool] {
  let options = cli.parse(args, {verbose: "Bool"})?
  Ok(options.verbose)
}
print ${parse(["--verbose"])?}
