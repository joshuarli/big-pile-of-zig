type Package = module {
  export proc build() [process, error] -> Result[Unit, Error]
}
let package = module.load(p"package.xsh")?.require(Package)?
let r = package.build()
print (r is Err(_))
