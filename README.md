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
- faces, shown by the buffer backend;
- a plugin system for node kinds, effects and reducer wrappers;
- an optional interactive runtime, `tui-physics-app`;
- a bundled widget plugin, `tui-physics-widgets`;
- runnable examples in `examples/`;
- ERT coverage through Eldev.

Runtime dependency: **Emacs 29.1+ only**. `cl-lib` is built into Emacs. Eldev is
a development/test tool, not a runtime dependency.

## Quick start

Install the package from GitHub:

```elisp
(package-vc-install "https://github.com/fkr-0/tui-physics.el")
```

Then define and run an app:

```elisp
(require 'tui-physics-app)

(tui-physics-app-run
 (tui-physics-app
  :name "Counter"
  :state 0
  :view (lambda (count)
          (tui-physics-node
           :kind 'text :props (list :text (format "Count: %d" count))))
  :reducer (lambda (count impulse)
             (tui-physics-update
              (if (equal (tui-physics-impulse-payload impulse) "+")
                  (1+ count)
                count)))))
```

Press `+` to count and `q` to quit.

| library               | contents                                              |
| --------------------- | ----------------------------------------------------- |
| `tui-physics`         | pure core: scenes, layout, focus, rendering, plugins  |
| `tui-physics-app`     | optional runtime: keys, ticks, effects, resizing      |
| `tui-physics-widgets` | optional plugin: panel, border, progress, list, grid  |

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
| `:face`                      | face for the node rectangle; ignored by plain string output     |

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

## Interactive apps

`tui-physics-app` joins an initial state, a view and a reducer. Beyond the
required `:name`, `:view` and `:reducer` it accepts `:state`, `:plugins`,
`:tick-interval`, `:quit-keys`, `:width` and `:height`.

- Keys arrive as `key` impulses whose payload is a key description string:
  `"a"`, `"SPC"`, `"RET"`, `"TAB"`, `"<backtab>"`, `"<up>"`.
- `q` quits unless `:quit-keys` says otherwise. `C-c C-q` always quits.
- With `:tick-interval`, `tick` impulses advance a logical clock.
- Built-in effects are `message` (a string), `quit`, and `after`
  (`(:delay SECONDS :impulse IMPULSE)`).
- A failing effect becomes an `effect-error` impulse with a
  `(:type TYPE :error ERROR)` payload.

Use `tui-physics-app-send` to deliver impulses from processes, timers or other
code. It does nothing once the app has stopped.

## Plugins

A plugin is a value bundling any of these extension points:

| extension point | purpose                                    | used by |
| --------------- | ------------------------------------------ | ------- |
| `:kinds`        | new node kinds                             | core    |
| `:effects`      | handlers `(app payload)` that perform IO   | runtime |
| `:wrap-reducer` | middleware around the application reducer  | runtime |
| `:start`        | function of the app, called when it starts | runtime |

There are three sorts of node kind:

| sort      | supply                      | result                                  |
| --------- | --------------------------- | --------------------------------------- |
| composite | `:expand`                   | a scene built from other kinds          |
| leaf      | `:measure` and `:paint`     | rows of text for the given width/height |
| container | `:measure` and `:layout`    | one rectangle per child                 |

This plugin adds a composite `button` and a `beep` effect:

```elisp
(defconst my-plugin
  (tui-physics-plugin
   :name 'my-plugin
   :kinds
   (list (tui-physics-kind
          'button
          :expand
          (lambda (node)
            (tui-physics-node
             :kind 'text
             :props (list :text (format "[ %s ]"
                                        (plist-get (tui-physics-node-props node)
                                                   :label)))))))
   :effects
   (list (cons 'beep (lambda (_app _payload) (ding))))))
```

The expansion takes over the key, size, grow, focus and face properties of the
original node, so `button` can be focused and laid out like a primitive.

Make a plugin available in one of three ways:

```elisp
;; To one app.
(tui-physics-app :name "Mine" :view #'my-view :reducer #'my-reducer
                 :plugins (list my-plugin))

;; To everything, for example from an init file.
(tui-physics-register-plugin my-plugin)

;; To a stretch of code, for example in a test.
(tui-physics-with-registry (tui-physics-registry my-plugin)
  (tui-physics-render-string
   (tui-physics-node :kind 'button :props '(:label "OK")) 10 1))
```

Loading a plugin file should only define the plugin, not register it.
Conflicting kinds or effects, and missing `:requires`, are errors at
registration. Registering a plugin again under the same name replaces it.

### Bundled widgets

`tui-physics-widgets-plugin` provides:

| kind       | properties                                    |
| ---------- | --------------------------------------------- |
| `panel`    | `:title`, `:padding`, `:gap`; wraps children  |
| `border`   | `:title`                                      |
| `progress` | `:value` from 0 to 1                          |
| `list`     | `:items`, `:selected`, `:selected-face`       |
| `grid`     | `:columns`, `:gap`; wraps children            |

## Examples

| file                              | shows                                           |
| --------------------------------- | ----------------------------------------------- |
| `demo.el`                         | static scene, no runtime                        |
| `tui-physics-example-counter.el`  | smallest interactive app                        |
| `tui-physics-example-todo.el`     | text input, focus, saving through an effect     |
| `tui-physics-example-monitor.el`  | ticks, live sampling, dashboard layout          |
| `tui-physics-example-bounce.el`   | deterministic animation on a custom container   |
| `tui-physics-example-sparkline.el`| plugin adding a leaf kind                       |
| `tui-physics-example-undo.el`     | plugin wrapping any reducer                     |

Run one from the repository root, in a terminal or a graphical frame:

```bash
emacs -Q -L . -L examples -l tui-physics-example-todo -f tui-physics-example-todo
```

## Public API map

```text
scene
  tui-physics-node
  tui-physics-node-*
  tui-physics-walk
  tui-physics-validate-scene
  tui-physics-expand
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

plugins
  tui-physics-plugin / tui-physics-plugin-*
  tui-physics-kind / tui-physics-kind-*
  tui-physics-registry / tui-physics-registry-*
  tui-physics-registry-add
  tui-physics-register-plugin
  tui-physics-with-registry
  tui-physics-active-registry

runtime (tui-physics-app)
  tui-physics-app / tui-physics-app-state
  tui-physics-app-run
  tui-physics-app-start
  tui-physics-app-send
  tui-physics-app-render
  tui-physics-app-add-cleanup
  tui-physics-app-stop
  tui-physics-app-quit

widgets (tui-physics-widgets)
  tui-physics-widgets-plugin
```

## Current boundaries

The current implementation is deliberately small rather than pretending to be a
full terminal emulator.

- `:padding` is uniform rather than per-edge.
- Text does not wrap automatically.
- The fixed-cell text backend currently requires display-width-one glyphs. Wide
  glyph/grapheme handling should be added as a backend capability with dedicated
  cell-width tests rather than hidden heuristics.
- The core has no effect executor, scheduler or event loop. Those live in the
  optional `tui-physics-app` runtime.
- The runtime handles keyboard input only, not the mouse.

These are explicit scope boundaries, not stateful compatibility layers.

## Development

Requirements: Emacs 29.1+ and Eldev.

```bash
eldev test
eldev lint
eldev compile --warnings-as-errors
git diff --check
```

To release: set the version in `tui-physics.el` and
`tui-physics-widgets-plugin`, date the entry in [`CHANGELOG.md`](CHANGELOG.md),
run the checks above, commit, tag `vX.Y.Z`, and run `eldev package`.

See [`docs/architecture.md`](docs/architecture.md) for invariants and extension
guidance.
