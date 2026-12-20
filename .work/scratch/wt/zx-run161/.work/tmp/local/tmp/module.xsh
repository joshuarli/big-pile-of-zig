type Package = module {
 export proc build() [process, error] -> Result[Unit, Error]
}
let package = module.load(p"/work/sub.xsh")?.require(Package)?
package.build()?
