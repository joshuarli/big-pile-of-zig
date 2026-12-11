let out = run.text --cpumax=25 /bin/sh -ec r"""
for attempt in 1 2 3 4 5; do
  membership=$(sed -n 's/^0:://p' /proc/self/cgroup)
  case "$membership" in
    */xsh-run-*)
      path="${CGROUP_MOUNT:-/sys/fs/cgroup}/${membership#/}"
      test "$(cat "$path/cpu.max")" = "25000 100000"
      grep -qx "$$" "$path/cgroup.procs"
      printf '%s\n' "$path"
      exit 0
      ;;
  esac
  sleep 0.05
done
exit 41
""" ?
let scope_path = fp"{out.trim()}"
let remains = scope_path.exists()?
assert !remains
print "real cpu.max and child membership verified, scope removed"
