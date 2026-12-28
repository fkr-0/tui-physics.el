# Changelog

This project follows [Semantic Versioning](https://semver.org/). While the major
version is 0, a minor release may change the public API.

## [0.1.0] - 2026-12-28

First public release. Development versions before it were never published, and
used the number 0.2.0; "Fixed" and "Changed" below are relative to those.

### Added

- Plugin system: `tui-physics-plugin`, `tui-physics-kind` and an immutable
  `tui-physics-registry`. Plugins contribute composite, leaf and container node
  kinds, effect handlers, reducer wrappers and start hooks.
- `tui-physics-app`: an optional runtime with keyboard input, ticks, effect
  execution, window resizing and cleanup.
- `tui-physics-widgets`: a bundled plugin with `border`, `panel`, `progress`,
  `list` and `grid` kinds.
- `:face` on every node, and `face` text properties in text content. The buffer
  backend shows them; string output stays plain unless asked for styled text.
- Examples: counter, todo list, system monitor and bouncing ball, plus
  standalone sparkline and undo plugins.

### Fixed

- Growing children no longer exceed `:max-width` or `:max-height`; the space
  they give up goes to the other growing children.
- `:padding` on a `text` node now moves and clips its text. Previously it only
  enlarged the node.
- `tui-physics-render-buffer` no longer resets the buffer's local variables on
  every render.

### Changed

- Placements have a new `content` slot holding the rows to paint, so a frame can
  be rendered without the plugins that produced it.

[0.1.0]: https://github.com/fkr-0/tui-physics.el/releases/tag/v0.1.0
