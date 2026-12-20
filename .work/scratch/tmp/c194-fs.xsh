err[zxsh.unsupported]: `fs.dirs` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:51:10
    assert fs.dirs(root)? |> any .name == "nested"
           ^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this stage before pipeline first is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:107:16
    let normal = fs.files(root, stat: use_stat)
                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.dirs` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:247:10
    assert fs.dirs(src)? |> any .name == "nested"
           ^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.install_as` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:280:3
    fs.install_as(file, fp"{root}/install-as/data.txt", 0o600, current_user, current_group)
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.remove_manifest` with named arguments is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:298:25
    let manifest_result = fs.remove_manifest(root, [p"renamed.txt", p"missing.txt"], missing_ok: true, prune_dirs: false)?
                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.user_root` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:318:14
    let home = fs.user_root("home")?
               ^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.project_root` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:321:17
    let project = fs.project_root("cache", "dev", "LaputaSystems", "xsh-test")?
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:322:3
    project.mkdir(p"project-directories-check", parents: true)
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: this method is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:324:3
    project.remove(p"project-directories-check", dir: true)
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.user_root` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:326:19
    test.error_kind(fs.user_root("bogus"), "fs-dir")
                    ^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.project_root` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:327:19
    test.error_kind(fs.project_root("bogus", "dev", "LaputaSystems", "xsh-test"), "fs-dir")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.install_as` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:936:3
    fs.install_as(copied_tool, installed, 0o755, me, grp)
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.remove_manifest` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:938:17
    let removed = fs.remove_manifest(fp"{root}/image", [p"usr/bin/tool"])?
                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.remove_manifest` with named arguments is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:946:19
    test.error_kind(fs.remove_manifest(fp"{root}/image", [p"../escape"], missing_ok: true), "fs-remove-manifest")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[check.stream-input]: structured pipelines require Stream or List input
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:959:11
    assert (process.list() |> count()) > 0
            ^^^^^^^^^^^^^^ structured pipelines require Stream or List input

err[zxsh.unsupported]: `fs.lock_identity` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1027:14
    let held = fs.lock_identity(lock)?
               ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.lock_identity` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1034:19
    test.error_kind(fs.lock_identity(alias), "fs-lock", message: "lock handle is not active")
                    ^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.lock_identity` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1042:18
    let original = fs.lock_identity(held)?
                   ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.rewrite_locked` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1046:3
    fs.rewrite_locked(held, bytes.from_text("fence"))
    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.lock_identity` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1049:10
    assert fs.lock_identity(held)? == original
           ^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.rewrite_locked` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1053:19
    test.error_kind(fs.rewrite_locked(alias, bytes.from_text("closed")), "fs-lock", message: "lock handle is not active")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.rewrite_locked` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1055:19
    test.error_kind(fs.rewrite_locked(shared, bytes.from_text("shared")), "fs-lock", message: "rewrite requires an exclusive regular-file lock")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported

err[zxsh.unsupported]: `fs.rewrite_locked` is not supported by zxsh yet
  /home/josh/repos/big-pile-of-zig/.work/tmp/pin161/tests/xsh/stdlib/fs.xsh:1059:19
    test.error_kind(fs.rewrite_locked(directory, bytes.from_text("directory")), "fs-lock", message: "rewrite requires an exclusive regular-file lock")
                    ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ unsupported
xsht check: 1 file in 0.04s (thread time by stage: discover 0.00s, load 0.00s, check 0.04s)
