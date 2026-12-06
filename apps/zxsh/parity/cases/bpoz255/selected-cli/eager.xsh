# ordinary preparation
use early
use independent
use late
cli main selected() { print ${independent.value() + late.value()} }
cli main omitted() { print ${early.value()} }
