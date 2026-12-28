# TUI Physics

`tui-physics.el` is a small, dependency-light Emacs Lisp toolkit for building
generic UIs and TUIs from declarative scene descriptions.

Its design centers on **TUI physics**: a terminal is bounded cell space with
explicit geometry, clipping, occlusion, focus, impulses, and time. Application
state produces a scene; layout derives placements; a backend projects those
placements. Renderers never own application state.

```text
application state
      |
      v
 declarative scene  +  viewport
      |                  |
      +--------+---------+
               v
        deterministic layout
               |
               v
       clipped placements
               |
               v
       backend projection

input / tick -> impulse -> reducer -> next state + actions + effects
```

## Status

The current public slice includes:

- declarative scene nodes with stable keys;
- scene validation and duplicate-identity rejection;
- row, column, stack, text, and spacer primitives;
- intrinsic measurement, fixed/fill dimensions, min/max constraints, grow
  weights, gaps, and uniform padding;
- bounded rectangles, inherited clipping, and deterministic stack occlusion;
- scene-derived focus order and wrapping forward/backward navigation;
- explicit key and tick impulses;
- reducer results with next state, semantic actions, and deferred effects;
- deterministic fixed-cell string rendering;
- an Emacs buffer backend that is strictly a projection;
- an executable Emacs demo in `examples/demo.el`;
- ERT coverage through Eldev.

Runtime dependency: **Emacs 29.1+ only**. `cl-lib` is built into Emacs. Eldev is
a development/test tool, not a runtime dependency.

## Scene API

A scene is plain inspectable data:

```elisp
(tui-physics-node
 :kind 'row
 :key 'main
 :props '(:gap 1 :padding 1)
 :children
 (list
  (tui-physics-node
   :kind 'text
   :key 'menu
   :props '(:text "Files" :width 10 :focusable t))
  (tui-physics-node
   :kind 'text
   :key 'content
   :props '(:text "Declarative content" :grow 1))))
```

Supported layout kinds:

| kind     | physical behavior                                      |
| -------- | ------------------------------------------------------ |
| `row`    | lays children left-to-right with optional `:gap`       |
| `column` | lays children top-to-bottom with optional `:gap`       |
| `stack`  | overlays children; later children occlude earlier ones |
| `text`   | paints unwrapped text into its assigned cells          |
| `spacer` | occupies space and can paint a `:fill-char`            |

Common properties:

| property                     | meaning                                                         |
| ---------------------------- | --------------------------------------------------------------- |
| `:width`, `:height`          | non-negative fixed cell count or symbol `fill`                  |
| `:min-width`, `:max-width`   | explicit horizontal bounds                                      |
| `:min-height`, `:max-height` | explicit vertical bounds                                        |
| `:grow`                      | non-negative weight for remaining space on the parent main axis |
| `:gap`                       | cell gap between row/column children                            |
| `:padding`                   | uniform inner padding in cells                                  |
| `:focusable`                 | include a keyed node in focus navigation                        |
| `:disabled`                  | exclude a focusable node from focus navigation                  |
| `:text`                      | text payload for a `text` node                                  |
| `:fill-char`                 | one-cell character used to paint a node rectangle               |

`fill` implies a grow weight of one on the parent's main axis unless `:grow` is
given explicitly.

## Layout semantics

Layout is deterministic and returns data rather than touching a terminal:

```elisp
(let* ((scene (tui-physics-node
               :kind 'row :key 'root
               :children
               (list
                (tui-physics-node :kind 'text :key 'left
                                  :props '(:text "L" :width 4))
                (tui-physics-node :kind 'text :key 'right
                                  :props '(:text "R" :grow 1)))))
       (frame (tui-physics-layout scene 20 3)))
  (tui-physics-frame-find frame 'right))
```

The root rectangle is always the viewport. Child intrinsic/fixed bases are
conserved. Positive free space is distributed deterministically by grow weight.
Overflow is **not silently shrunk**; physical extents remain inspectable while
each placement carries an inherited clip rectangle bounded by its ancestors and
the viewport.

This distinction matters: allocation answers “where would the object physically
be?” while clipping answers “which cells are currently observable?”.

## Focus

Focus is derived from the scene instead of hidden in renderer keymaps:

```elisp
(tui-physics-focus-order scene)
;; => (menu content)

(tui-physics-focus-next scene 'menu)
;; => content

(tui-physics-focus-next scene 'menu 'backward)
;; => content   ; wrapping navigation
```

Focusable nodes must have stable keys. Reusing the same non-nil key in one scene
is rejected.

## Events, state transitions, effects, and time

Input and time are explicit impulses. Reducers stay under application control:

```elisp
(defun counter-reducer (state impulse)
  (pcase (tui-physics-impulse-type impulse)
    ('key
     (if (eq (tui-physics-impulse-payload impulse) ?+)
         (tui-physics-update
          (1+ state)
          '((increment . 1))
          (list (tui-physics-effect 'persist (1+ state))))
       (tui-physics-update state)))
    ('tick
     (tui-physics-update state))
    (_
     (tui-physics-update state))))

(tui-physics-dispatch 0 (tui-physics-key-impulse ?+ 10) #'counter-reducer)
```

`tui-physics-dispatch` does not execute effects. An outer runtime may interpret
them after the pure transition. Tick creation also never reads wall-clock time:

```elisp
(tui-physics-tick-impulse 42 0.25)
```

That makes animation and async scheduling reproducible in tests.

## Backends

### Deterministic text

```elisp
(tui-physics-render-string scene 40 8)
```

The text backend is a fixed-cell projection and is useful for snapshot-style
tests.

### Emacs buffer projection

```elisp
(with-current-buffer (get-buffer-create "*demo*")
  (tui-physics-render-buffer scene 40 8))
```

The buffer stores only `tui-physics-buffer-frame`, the last projected frame.
Application state remains outside the backend.

### Demo

Load `examples/demo.el`, then run:

```text
M-x tui-physics-demo
```

The demo builds a scene from plain data and projects it into a regular Emacs
buffer.

## Public API map

```text
scene
  tui-physics-node
  tui-physics-node-*
  tui-physics-walk
  tui-physics-validate-scene
  tui-physics-measure

geometry/layout
  tui-physics-rect
  tui-physics-rect-*
  tui-physics-rect-intersection
  tui-physics-layout
  tui-physics-frame-*
  tui-physics-placement-*
  tui-physics-frame-find

focus
  tui-physics-focus-order
  tui-physics-focus-next

impulses/transitions
  tui-physics-impulse / tui-physics-impulse-*
  tui-physics-key-impulse
  tui-physics-tick-impulse
  tui-physics-update / tui-physics-update-*
  tui-physics-effect / tui-physics-effect-*
  tui-physics-dispatch

projection
  tui-physics-render-frame-string
  tui-physics-render-string
  tui-physics-render-buffer
```

## Current boundaries

The current implementation is deliberately small rather than pretending to be a
full terminal emulator.

- `:padding` is uniform rather than per-edge.
- Text does not wrap automatically.
- The fixed-cell text backend currently requires display-width-one glyphs. Wide
  glyph/grapheme handling should be added as a backend capability with dedicated
  cell-width tests rather than hidden heuristics.
- There is no built-in effect executor, async scheduler, event loop, widget
  lifecycle, or application store. Those are intentionally outside the pure
  core.
- Styling/faces are not yet part of the renderer-neutral scene model.

These are explicit scope boundaries, not stateful compatibility layers.

## Development

Requirements: Emacs 29.1+ and Eldev.

```bash
eldev test
eldev lint
eldev compile
git diff --check
```

See [`docs/architecture.md`](docs/architecture.md) for invariants and extension
guidance.
