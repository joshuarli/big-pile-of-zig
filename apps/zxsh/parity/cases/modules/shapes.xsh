##! Shapes.

## A scene.
export type Scene = {name: Str, size: Int = 1}
type Hidden = {x: Int}
## Makes a scene.
export pure make(name: Str) -> Scene {
  Scene(name:)
}
