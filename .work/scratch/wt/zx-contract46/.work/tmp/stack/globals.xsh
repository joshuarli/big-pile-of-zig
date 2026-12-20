##! A program with a nested module global.
type Leaf = module { export let version: Int }
type Peer = module { export pure get() -> Int }
let snapshot = module.load(p"leaf.xsh")?.require(Leaf)?
## Reads the snapshot.
export pure get() -> Int { snapshot.version }
## Reads the snapshot in a fresh module instance.
export proc again() [fs, error] -> Result[Int, Error] {
  let child = module.load(p"globals.xsh")?.require(Peer)?
  child.get()
}
