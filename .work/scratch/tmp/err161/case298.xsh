type Word = Union[Str, Path]
type One = Union[Str]
type Twice = Union[Str, Str]
type Contained = Union[Int, UInt]
type Loose = Union[Str, Any]
type Maybe = Union[Str, Int?]
type Nullable = Union[Str, Null]
type Nested = Union[Word, Int]
type Lazy = Union[Str, Stream[Int]]
type Either[T] = Union[T, Str]
type Collapsed = Either[Str]
type Kept = Either[Int]

error BuildError = Failed(reason: Str)

type Family = Union[BuildError, Error]

let kept: Kept = 1
print ${kept == 1}
