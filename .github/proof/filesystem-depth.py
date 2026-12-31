import errno, json, os, pathlib, platform, tempfile

# Ordinary unprivileged dirfd-relative operations, only a private newly-created tree.
# Report the first failing operation and depth, not a fabricated pass or skipped case.
# Never alter kernel, mount, container, or security settings.
base = pathlib.Path(os.environ['DEPTH_SCRATCH']).resolve(strict=True)
assert base.is_dir() and os.getuid() != 0
print(json.dumps({'kind':'environment','pid':os.getpid(),'uid':os.getuid(),'host':platform.uname()._asdict(),'base':str(base),'path_max':os.pathconf(base,'PC_PATH_MAX'),'name_max':os.pathconf(base,'PC_NAME_MAX')}),flush=True)
for component, limit in [('x'*200,52),('a',5000),('a',32768)]:
    with tempfile.TemporaryDirectory(prefix='native-depth-precondition-',dir=base) as root:
        fd=os.open(root,os.O_RDONLY|os.O_DIRECTORY)
        depth=0; fault=None
        try:
            for _ in range(limit):
                op='mkdir'
                try:
                    os.mkdir(component,mode=0o700,dir_fd=fd)
                    op='open'
                    next_fd=os.open(component,os.O_RDONLY|os.O_DIRECTORY,dir_fd=fd)
                except OSError as e:
                    fault={'op':op,'errno':e.errno,'name':errno.errorcode.get(e.errno),'depth':depth}
                    if op=='open': os.rmdir(component,dir_fd=fd)
                    break
                os.close(fd);fd=next_fd;depth+=1
            print(json.dumps({'kind':'probe','component_bytes':len(component),'requested_depth':limit,'created_depth':depth,'fault':fault}),flush=True)
        finally:
            for _ in range(depth):
                parent=os.open('..',os.O_RDONLY|os.O_DIRECTORY,dir_fd=fd)
                os.close(fd);fd=parent;os.rmdir(component,dir_fd=fd)
            os.close(fd)
