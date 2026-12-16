##! Inferred require target fixture.
type Manifest = {jobs: UInt}
let raw: Any = {jobs: 4}
let value: Manifest = raw.require(Manifest)?
print ${value.jobs}
