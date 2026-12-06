##! Producers that emit live handles, for the BPOZ-258 module-qualified cases.

## Emit two children.
export stream children() [process, error] -> Stream[ProcessHandle] {
  yield spawn run sleep 30 ?
  yield spawn run sleep 30 ?
}

## Delegate children through a second producer.
export stream delegated_children() [process, error] -> Stream[ProcessHandle] {
  yield @children()
}

## Delegate a materialized handle list.
export stream listed_children() [process, error] -> Stream[ProcessHandle] {
  yield @[spawn run sleep 30 ?, spawn run sleep 30 ?]
}

## Emit temporary roots.
export stream roots() [fs, error] -> Stream[FsRoot] {
  yield fs.tempdir()?
  yield fs.tempdir()?
}

## Delegate roots.
export stream delegated_roots() [fs, error] -> Stream[FsRoot] {
  yield @roots()
}

## A failure that owns a child.
export error ChildError = Owned(child: ProcessHandle)

stream error_children() [process, error] -> Stream[Int] {
  let child = spawn run sleep 30 ?
  Err(ChildError.Owned(child:))?
}

## Delegate a resource-bearing failure.
export stream delegated_errors() [process, error] -> Stream[Int] {
  yield @error_children()
}
