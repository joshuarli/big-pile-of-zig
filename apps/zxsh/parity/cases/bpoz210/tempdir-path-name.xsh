let root = fs.cwd()?
let scoped = fp"{root}/scoped"
tempdir scratch at scoped {
  print $scratch.name
  fp"{scratch}/inside".write("payload")
}
print ${scoped.exists()?}
