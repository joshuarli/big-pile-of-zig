##! A repository tool.

proc default_repo() [io] -> Str {
  print "DEFAULT-EVALUATED"
  "/srv/repo"
}

print "TOP-LEVEL"

## Check a repository.
##
## Detail that the listing leaves out.
cli main repo check(repo: Str = default_repo(), deep_scan: Bool = false) [io] {
  print f"check {repo} {deep_scan}"
}

## Synchronize a repository with its mirrors.
cli main repo sync_all(target: Str, jobs: Int = 2) {
  print f"sync {target} {jobs}"
}

cli main status(...names: List[Str]) {
  print f"status {names.join(",")}"
}
