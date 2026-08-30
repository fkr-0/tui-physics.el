;;; tui-physics.el --- Declarative UI/TUI physics toolkit -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: tui-physics.el contributors
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: terminals, ui, tools
;; URL: https://example.invalid/tui-physics.el

;;; Commentary:

;; TUI Physics models user interfaces as declarative scene graphs with explicit
;; spatial, temporal, focus, and interaction constraints.  This bootstrap keeps
;; the core deliberately small so the public model can evolve from tests and
;; concrete backends instead of prematurely baking one renderer into the API.

;;; Code:

(require 'cl-lib)

(cl-defstruct (tui-physics-node
               (:constructor tui-physics--node-create))
  "Declarative UI node.
KIND identifies the semantic node type.  KEY is stable identity across frames.
PROPS is a property list.  CHILDREN is a list of `tui-physics-node' values."
  kind
  key
  props
  children)

(defun tui-physics-node (&rest declaration)
  "Create a validated declarative node from DECLARATION.

DECLARATION accepts :kind, :key, :props and :children.  :kind is required.
This intentionally small constructor is the bootstrap seam for the later scene
model and renderer-independent validation rules."
  (let ((kind (plist-get declaration :kind))
        (key (plist-get declaration :key))
        (props (or (plist-get declaration :props) nil))
        (children (or (plist-get declaration :children) nil)))
    (unless kind
      (error "TUI node requires :kind"))
    (unless (listp props)
      (error "TUI node :props must be a property list"))
    (unless (cl-every #'tui-physics-node-p children)
      (error "TUI node :children must contain only TUI nodes"))
    (tui-physics--node-create
     :kind kind
     :key key
     :props props
     :children children)))

(defun tui-physics-walk (node function)
  "Visit NODE depth-first, calling FUNCTION once for each node."
  (funcall function node)
  (dolist (child (tui-physics-node-children node))
    (tui-physics-walk child function))
  node)

(provide 'tui-physics)

;;; tui-physics.el ends here
