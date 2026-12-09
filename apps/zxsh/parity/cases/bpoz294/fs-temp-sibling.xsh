proc shape(outcome: Result[Path], dir: Path) -> Str {
  match outcome {
    Ok(sibling) => {
      let text = f"{sibling}".replace(f"{dir}", with: "DIR")
      let base = f"{sibling.basename()}"
      f"ok {text.byte_len()} parent {f"{sibling.parent()}".replace(f"{dir}", with: "DIR")} base {base.byte_len()} {base.starts_with(".")} {base.ends_with(".tmp")}"
    }
    Err(failure) => f"failed errno {failure.errno ?? -1} notfound {failure is NotFound}: {failure.message.replace(f"{dir}", with: "DIR")}"
  }
}

tempdir dir {
  print shape(fs.temp_sibling(fp"{dir}/target"), dir)
  print shape(fs.temp_sibling(fp"{dir}/missing/target"), dir)
  print shape(fs.temp_sibling(fp"{dir}/sub/"), dir)
  print shape(fs.temp_sibling(fp"{dir}/sub/."), dir)
  print shape(fs.temp_sibling(p"plain"), dir)
  print shape(fs.temp_sibling(p"./plain"), dir)
  print shape(fs.temp_sibling(p"a/b"), dir)
  print shape(fs.temp_sibling(p"/"), dir)
  print shape(fs.temp_sibling(fp"{dir}/.."), dir)
  let one = fs.temp_sibling(fp"{dir}/x")?
  print f"unused {! one.exists()?} differs {one != fs.temp_sibling(fp"{dir}/x")?}"
}
