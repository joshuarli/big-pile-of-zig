##! Kinds.
## File kind.
export enum Kind { File, Binary }
## Entry.
export type Entry = {name: Str, kind: Kind, count: Int = 0}
## Failure.
export error Broken = Bad(message: Str)
