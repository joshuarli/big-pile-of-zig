proc build(jobs: Int, other: Int) -> Int { jobs + other }
let options = {jobs: 4}
print ${build(...options)}
