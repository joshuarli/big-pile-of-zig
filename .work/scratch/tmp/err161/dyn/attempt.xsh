type Package = module {
  export proc build() [process] -> Result[Unit, Error]
}
let package = module.load(p"package.xsh")?.require(Package)?
package.build()?
