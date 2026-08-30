# TUI Physics

`tui-physics.el` is an Eldev-managed Emacs Lisp project for building generic UIs and TUIs from declarative scene descriptions.

The central design idea is **TUI physics**: terminal interfaces are treated as systems with explicit spatial, temporal, and interaction constraints rather than piles of imperative cursor mutations.

## Design principles

- **Declarative scene first** — application code describes desired UI state; renderers derive cells/widgets from that state.
- **Cells are physical space** — rows, columns, clipping, occlusion, collision, and minimum/maximum extents are explicit constraints.
- **Input is an impulse** — keys, mouse events, timers, and external events become actions that evolve state; render code does not own business state.
- **Focus has dynamics** — focus order, capture, modal pressure, and escape routes are modeled rather than hidden in ad-hoc keymaps.
- **Identity is conserved** — stable node identities let renderers preserve focus, selection, scroll positions, and incremental state across frames.
- **Time is explicit** — animation, retries, dwell, throttling, and async transitions use ticks/effects rather than arbitrary sleeps.
- **Backends are projections** — terminal text, Emacs buffers/windows, and future GUI surfaces consume the same declarative model when practical.
- **Deterministic core** — layout and state transitions should be pure enough to test without a live terminal.

A useful mental model is:

```text
state + declarations + viewport
             |
             v
          scene graph
             |
             v
     constraints / layout
             |
             v
      backend projection
             |
             v
   input/event -> action -> state
```

## Bootstrap API

The initial package exposes a tiny declarative node constructor and validation seam. The autonomous implementation program is expected to evolve this into a coherent scene graph, layout/constraint engine, event/effect model, renderer interfaces, examples, and test suite without sacrificing the declarative contract.

```elisp
(tui-physics-node
 :kind 'row
 :key 'main
 :props '(:gap 1)
 :children (list
            (tui-physics-node :kind 'text :props '(:text "left"))
            (tui-physics-node :kind 'text :props '(:text "right"))))
```

## Development

Requirements: Emacs 29.1+ and Eldev.

```bash
eldev test
eldev lint
eldev compile
```

The repository is registered with ws-bridge as project `tui-physics.el`.
