##! Kinds.

## A file kind.
export enum Kind { File, Binary, Tree(Int) }

## Why ownership is unknown.
export error OwnerError = Unowned | Conflict(file: Path, owner: Str)
