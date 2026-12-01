var options = {jobs: 4}
proc change() [io] -> Int { options.jobs = 9; print "changed"; 2 }
proc build(jobs: Int, other: Int) -> Int { jobs + other }
print ${build(...options, other: change())}
print $options.jobs
