# TUI Physics architecture

## Invariants

The toolkit is organized around a few invariants that should remain true as new backends or primitives are added.

1. **Scenes are declarations, not renderer objects.** A scene can be inspected, validated, measured, and laid out without opening a window or terminal.
2. **Viewport space is bounded.** Every frame begins with an explicit width and height in terminal cells.
3. **Physical extent and visibility are separate.** A placement has a rectangle and an inherited clip rectangle. Overflow may exist physically without becoming visible.
4. **Identity is stable data.** Non-nil node keys are unique within a scene. Focusable nodes require keys.
5. **Focus is derived from the scene.** A backend may present focus, but it does not invent focus order.
6. **Input and time are explicit.** Key input and ticks are values. Core code never sleeps or samples wall-clock time.
7. **Reducers are application-owned.** The core validates reducer results but does not own the application store.
8. **Effects are descriptions.** Dispatch returns effects but never runs IO.
9. **Backends project frames.** Projection may cache frame metadata, but must not become the authority for application state.
10. **Determinism wins over hidden convenience.** A behavior that depends on terminal capabilities, Unicode width, async scheduling, or platform policy belongs behind an explicit capability or backend boundary.

## Data flow

```text
             application
                state
                  |
                  v
             scene builder
                  |
                  v
              scene tree
                  |
          validate / measure
                  |
                  v
viewport -----> layout
                  |
                  v
        ordered placements
          rect + clip
                  |
          +-------+-------+
          |               |
          v               v
      text backend     Emacs backend

key/timer/external event
          |
          v
       impulse
          |
          v
 state -> reducer -> update
                   /  |  \
                  /   |   \
            state  actions effects
```

## Scene model

`tui-physics-node` carries four things:

```text
kind       semantic/layout primitive
key        stable identity across frames, optional unless focusable
props      declarative constraints/content
children   ordered child scene nodes
```

Order is meaningful. Rows and columns use it spatially, focus uses depth-first scene order, and stacks use later-child-wins occlusion.

The core currently recognizes five layout primitives: `row`, `column`, `stack`, `text`, and `spacer`. Adding a primitive should require deterministic measurement, deterministic placement, tests for clipping, and clear backend behavior.

## Measurement and allocation

Measurement answers intrinsic size before a concrete viewport is applied.

- text: maximum unwrapped line width by line count;
- row: child widths plus gaps by maximum child height;
- column: maximum child width by child heights plus gaps;
- stack: maximum child width by maximum child height;
- spacer: zero intrinsic size.

Uniform padding expands intrinsic size. Fixed integer width/height replaces the intrinsic dimension. Min/max constraints clamp the result. Contradictory min/max bounds are rejected.

During row/column layout, each child starts with a main-axis basis:

```text
fixed integer -> fixed cell basis
fill          -> zero basis plus implicit grow weight 1
otherwise     -> intrinsic basis
```

The basis is then clamped by min/max. Remaining positive cells are distributed by `:grow` weight. Integer division is deterministic and remainder cells are handed to eligible children in scene order.

If bases exceed the available viewport, the core does not mutate them to make the numbers look convenient. Children retain their physical rectangles and visibility is reduced by clipping.

## Clipping and occlusion

Every placement has:

```text
rect = physical allocation
clip = intersection(rect, ancestor clip)
```

The root clip is the viewport. Descendant clips can therefore never escape the viewport or an ancestor's visible region.

The current fixed-cell renderer walks placements in scene order. A later placement overwrites an earlier cell. This gives stacks an explicit painter's-order occlusion model without storing a mutable z-buffer in application state.

## Stable identity and focus

Keys are compared with `equal`, which permits symbols, strings, numbers, or small structural identities. Duplicate non-nil keys are rejected within a scene.

Focus order is a pure projection of the scene:

```text
scene depth-first order
  -> keep :focusable
  -> reject :disabled
  -> stable key sequence
```

Navigation wraps forward or backward. A missing current key is treated as no current focus, which makes reconciliation after a scene change deterministic.

A future spatial focus algorithm can coexist with this ordered model, but should consume layout/frame data and return a key; it should not hide focus in backend-local mutable state.

## Impulses, reducers, and effects

`tui-physics-impulse` is intentionally generic. The package provides key and tick constructors, while applications may create additional impulse types for mouse, resize, network, process, or domain events.

A reducer has this shape:

```text
(state, impulse) -> tui-physics-update
```

The update contains:

```text
state    next application state
actions  inspectable semantic facts produced by the transition
effects  descriptions of IO/async work for an outer runtime
```

No effect executor is provided. That prevents the core from accidentally becoming a scheduler, process manager, or application framework.

## Backend contract

A backend consumes scene/frame data and produces a projection.

The built-in fixed-cell text backend is deliberately strict: each rendered glyph must occupy exactly one display cell. This keeps the cell model true for the supported subset instead of pretending a Lisp character always equals a terminal cell. Wide glyph/grapheme support should be implemented as an explicit backend capability with tests covering display width and clipping.

The Emacs buffer backend computes a frame, renders it, and replaces buffer contents. It stores only the last frame as projection metadata. It does not own state, focus, actions, effects, or timing.

## Extension checklist

Before adding a feature, ask:

```text
Does it change scene meaning?
  -> represent it as declarative data and validate it.

Does it change physical placement?
  -> implement pure measurement/layout and clipping tests.

Does it react to input or time?
  -> make it an impulse and reducer concern.

Does it perform IO or async work?
  -> return an effect; execute outside the core.

Does it depend on Emacs/terminal capabilities?
  -> put it behind a backend/capability boundary.

Does it require hidden mutable identity?
  -> first ask whether a stable scene key or explicit application state solves it.
```

Dependencies should only be added when an executable requirement cannot be met cleanly with Emacs built-ins. A new dependency must buy a concrete capability and should not be introduced merely to shorten a small deterministic helper.
