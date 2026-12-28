;;; tui-physics.el --- Declarative UI/TUI physics toolkit -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: tui-physics.el contributors
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: terminals, ui, tools
;; URL: https://github.com/fkr-0/tui-physics.el

;;; Commentary:

;; TUI Physics treats a terminal viewport as bounded physical space.  Programs
;; describe a scene; pure layout turns that scene into clipped placements; a
;; renderer projects those placements into cells.  Input and time are explicit
;; impulses passed to application reducers, while stable node keys model
;; identity and focus across frames.
;;
;; Plugins extend the vocabulary with new node kinds.  They are plain values
;; collected in an immutable registry; see `tui-physics-plugin'.
;;
;; This file intentionally owns no application state and no renderer state.
;; Its deterministic core is useful both for tests and for real projections.

;;; Code:

(require 'cl-lib)

(cl-defstruct (tui-physics-node
               (:constructor tui-physics--node-create))
  "A declarative UI node.
KIND is a semantic/layout primitive.  KEY is stable identity across frames.
PROPS is a property list.  CHILDREN is a list of `tui-physics-node' values."
  kind
  key
  props
  children)

(cl-defstruct (tui-physics-rect
               (:constructor tui-physics--rect-create))
  "A rectangle in terminal-cell coordinates."
  x y width height)

(cl-defstruct (tui-physics-placement
               (:constructor tui-physics--placement-create))
  "The renderer-independent placement of one declarative node."
  key kind rect clip props
  ;; List of strings to paint inside the padded rectangle, one per row.
  content)

(cl-defstruct (tui-physics-frame
               (:constructor tui-physics--frame-create))
  "A deterministic layout result for one bounded viewport."
  width height placements)

(cl-defstruct (tui-physics-impulse
               (:constructor tui-physics-impulse (type &optional payload at)))
  "An explicit input or time impulse presented to an application reducer."
  type payload at)

(cl-defstruct (tui-physics-effect
               (:constructor tui-physics-effect (type &optional payload)))
  "A declarative request for work outside the pure application reducer."
  type payload)

(cl-defstruct (tui-physics-update
               (:constructor tui-physics-update (state &optional actions effects)))
  "The result of reducing one impulse.
STATE is the next application state.  ACTIONS are inspectable semantic actions.
EFFECTS is a list of `tui-physics-effect' values for an outer runtime to run."
  state actions effects)

;;;; Plugins

(cl-defstruct (tui-physics-kind
               (:constructor tui-physics--kind-create))
  "A node kind contributed by a plugin.  See function `tui-physics-kind'."
  name validate expand measure layout paint)

(cl-defstruct (tui-physics-plugin
               (:constructor tui-physics--plugin-create))
  "A named bundle of extensions.  See function `tui-physics-plugin'."
  name version requires kinds effects wrap-reducer start)

(cl-defstruct (tui-physics-registry
               (:constructor tui-physics--registry-create))
  "An immutable, conflict-checked collection of plugins."
  plugins kinds effects)

(defconst tui-physics-primitive-kinds '(row column stack text spacer)
  "Node kinds implemented by the core.  Plugins cannot redefine them.")

(defconst tui-physics--inherited-props
  '(:width :height :min-width :max-width :min-height :max-height
    :grow :focusable :disabled :face)
  "Properties an expansion root inherits from the node it replaces.")

(defconst tui-physics--expansion-limit 64
  "Maximum number of nested expansions before reporting a cycle.")

(defvar tui-physics-active-registry nil
  "Registry consulted for plugin kinds, or nil for primitives only.
Change it with `tui-physics-register-plugin', or bind it for a dynamic extent
with `tui-physics-with-registry'.")

(defun tui-physics-kind (name &rest definition)
  "Define node kind NAME from the property list DEFINITION.

A composite kind supplies only :expand, a function of NODE returning a
replacement node built from other kinds.  The replacement takes over the key of
NODE, and inherits its size, grow, focus and face properties unless it sets
them itself.

Any other kind supplies :measure, a function of NODE and CHILD-SIZES returning
an intrinsic (WIDTH . HEIGHT) without padding, and at least one of:

  :paint   function of NODE, WIDTH and HEIGHT returning a list of row strings;
  :layout  function of NODE, INNER-RECT and CHILD-SIZES returning one
           `tui-physics-rect' per child, in absolute cells.

CHILD-SIZES is a list of (WIDTH . HEIGHT).  WIDTH, HEIGHT and INNER-RECT exclude
padding.  Kinds without :layout cannot have children.

Every kind may supply :validate, a function of NODE that signals an error when
its properties are malformed.  All functions must be pure."
  (unless (and name (symbolp name))
    (error "Kind name must be a non-nil symbol: %S" name))
  (when (memq name tui-physics-primitive-kinds)
    (error "Cannot redefine primitive kind: %S" name))
  (let ((expand (plist-get definition :expand))
        (measure (plist-get definition :measure))
        (layout (plist-get definition :layout))
        (paint (plist-get definition :paint)))
    (if expand
        (when (or measure layout paint)
          (error "Kind %S mixes :expand with :measure, :layout or :paint" name))
      (unless (and measure (or layout paint))
        (error "Kind %S needs :expand, or :measure with :layout or :paint"
               name)))
    (tui-physics--kind-create
     :name name :validate (plist-get definition :validate)
     :expand expand :measure measure :layout layout :paint paint)))

(defun tui-physics-plugin (&rest declaration)
  "Create a plugin from the property list DECLARATION.

  :name          symbol identifying the plugin (required);
  :version       informational version string;
  :requires      names of plugins that must be registered earlier;
  :kinds         list of `tui-physics-kind' values;
  :effects       alist of (EFFECT-TYPE . HANDLER);
  :wrap-reducer  function from a reducer to a reducer;
  :start         function of an app, called when it starts.

The core interprets only :kinds.  The remaining extension points describe work
for an outer runtime such as `tui-physics-app'.  Creating a plugin has no side
effects."
  (let ((name (plist-get declaration :name))
        (kinds (plist-get declaration :kinds))
        (effects (plist-get declaration :effects)))
    (unless (and name (symbolp name))
      (error "Plugin requires a symbol :name"))
    (unless (cl-every #'tui-physics-kind-p kinds)
      (error "Plugin %S :kinds must contain `tui-physics-kind' values" name))
    (unless (cl-every (lambda (entry)
                        (and (consp entry) (symbolp (car entry))
                             (functionp (cdr entry))))
                      effects)
      (error "Plugin %S :effects must be an alist of functions" name))
    (tui-physics--plugin-create
     :name name :version (plist-get declaration :version)
     :requires (plist-get declaration :requires)
     :kinds kinds :effects effects
     :wrap-reducer (plist-get declaration :wrap-reducer)
     :start (plist-get declaration :start))))

(defun tui-physics-registry (&rest plugins)
  "Return a registry of PLUGINS.
Signal an error for duplicate plugins, kinds or effect types, and for
requirements that are not satisfied by an earlier plugin."
  (let (names kinds effects)
    (dolist (plugin plugins)
      (unless (tui-physics-plugin-p plugin)
        (error "Not a TUI plugin: %S" plugin))
      (let ((name (tui-physics-plugin-name plugin)))
        (when (memq name names)
          (error "Duplicate plugin: %S" name))
        (dolist (requirement (tui-physics-plugin-requires plugin))
          (unless (memq requirement names)
            (error "Plugin %S requires %S to be registered first"
                   name requirement)))
        (push name names)
        (dolist (kind (tui-physics-plugin-kinds plugin))
          (let ((kind-name (tui-physics-kind-name kind)))
            (when (assq kind-name kinds)
              (error "Plugin %S redefines kind %S" name kind-name))
            (push (cons kind-name kind) kinds)))
        (dolist (effect (tui-physics-plugin-effects plugin))
          (when (assq (car effect) effects)
            (error "Plugin %S redefines effect %S" name (car effect)))
          (push effect effects))))
    (tui-physics--registry-create
     :plugins plugins :kinds kinds :effects effects)))

(defun tui-physics-registry-add (registry &rest plugins)
  "Return a new registry extending REGISTRY with PLUGINS.
REGISTRY may be nil and is not modified.  A plugin whose name is already present
replaces the earlier one in place, so reloading a plugin file is safe."
  (let ((all (and registry
                  (copy-sequence (tui-physics-registry-plugins registry)))))
    (dolist (plugin plugins)
      (unless (tui-physics-plugin-p plugin)
        (error "Not a TUI plugin: %S" plugin))
      (let ((existing (cl-member (tui-physics-plugin-name plugin) all
                                 :key #'tui-physics-plugin-name)))
        (if existing
            (setcar existing plugin)
          (setq all (append all (list plugin))))))
    (apply #'tui-physics-registry all)))

(defun tui-physics-register-plugin (plugin)
  "Add PLUGIN to `tui-physics-active-registry' and return PLUGIN."
  (setq tui-physics-active-registry
        (tui-physics-registry-add tui-physics-active-registry plugin))
  plugin)

(defmacro tui-physics-with-registry (registry &rest body)
  "Evaluate BODY with REGISTRY as the active registry."
  (declare (indent 1) (debug t))
  `(let ((tui-physics-active-registry ,registry))
     ,@body))

(defun tui-physics--find-kind (name)
  "Return the active plugin kind called NAME, or nil."
  (and tui-physics-active-registry
       (cdr (assq name (tui-physics-registry-kinds
                        tui-physics-active-registry)))))

;;;; Scenes

(defvar-local tui-physics-buffer-frame nil
  "Last `tui-physics-frame' projected into the current buffer.
This is projection metadata, never application state.")

(defun tui-physics-node (&rest declaration)
  "Create a declarative node from DECLARATION.

DECLARATION accepts :kind, :key, :props and :children.  :kind is required.
Layout primitives are `row', `column', `stack', `text' and `spacer'; plugins
may contribute more kinds.  Structural validation is deliberately separate from
backend projection so applications can construct and inspect scenes before
rendering them."
  (let ((kind (plist-get declaration :kind))
        (key (plist-get declaration :key))
        (props (or (plist-get declaration :props) nil))
        (children (or (plist-get declaration :children) nil)))
    (unless kind
      (error "TUI node requires :kind"))
    (unless (and (listp props) (zerop (% (length props) 2)))
      (error "TUI node :props must be a property list"))
    (unless (and (listp children)
                 (cl-every #'tui-physics-node-p children))
      (error "TUI node :children must contain only TUI nodes"))
    (tui-physics--node-create
     :kind kind :key key :props props :children children)))

(defun tui-physics-walk (node function)
  "Visit NODE depth-first, calling FUNCTION once for each node."
  (funcall function node)
  (dolist (child (tui-physics-node-children node))
    (tui-physics-walk child function))
  node)

(defun tui-physics--nonnegative-integer-p (value)
  "Return non-nil when VALUE is an integer greater than or equal to zero."
  (and (integerp value) (>= value 0)))

(defun tui-physics--validate-dimension (node property)
  "Validate dimension PROPERTY on NODE when present."
  (let ((value (plist-get (tui-physics-node-props node) property)))
    (unless (or (null value)
                (eq value 'fill)
                (tui-physics--nonnegative-integer-p value))
      (error "%s must be a non-negative integer or `fill' on node %S"
             property (tui-physics-node-key node)))))

(defun tui-physics--adopt (node replacement)
  "Return REPLACEMENT carrying the identity and layout properties of NODE."
  (unless (tui-physics-node-p replacement)
    (error "Kind %S must expand to a TUI node" (tui-physics-node-kind node)))
  (let ((source (tui-physics-node-props node))
        (props (tui-physics-node-props replacement))
        inherited)
    (dolist (property tui-physics--inherited-props)
      (when (and (plist-member source property)
                 (not (plist-member props property)))
        (setq inherited (append inherited
                                (list property (plist-get source property))))))
    (tui-physics--node-create
     :kind (tui-physics-node-kind replacement)
     :key (or (tui-physics-node-key node) (tui-physics-node-key replacement))
     :props (append inherited props)
     :children (tui-physics-node-children replacement))))

(defun tui-physics--expand (node depth)
  "Expand composite kinds in NODE, having already expanded DEPTH levels."
  (let ((kind (tui-physics--find-kind (tui-physics-node-kind node))))
    (when (and kind (tui-physics-kind-validate kind))
      (funcall (tui-physics-kind-validate kind) node))
    (cond
     ((and kind (tui-physics-kind-expand kind))
      (when (>= depth tui-physics--expansion-limit)
        (error "Kind %S expands without end" (tui-physics-node-kind node)))
      (tui-physics--expand
       (tui-physics--adopt node (funcall (tui-physics-kind-expand kind) node))
       (1+ depth)))
     ((tui-physics-node-children node)
      (tui-physics--node-create
       :kind (tui-physics-node-kind node)
       :key (tui-physics-node-key node)
       :props (tui-physics-node-props node)
       :children (mapcar (lambda (child) (tui-physics--expand child depth))
                         (tui-physics-node-children node))))
     (t node))))

(defun tui-physics-expand (scene)
  "Return SCENE with every composite plugin kind replaced by its expansion.
Layout, measurement, validation and focus all operate on this expanded scene."
  (unless (tui-physics-node-p scene)
    (error "Scene root must be a TUI node"))
  (tui-physics--expand scene 0))

(defun tui-physics-validate-scene (node)
  "Validate NODE as a renderer-independent scene and return NODE.

Keys are optional, but every non-nil key must be unique within a scene.  A
focusable node must have a key.  Physical size, gap, padding and grow values
must be non-negative integers; width and height may additionally be `fill'.
Composite kinds are validated in expanded form."
  (tui-physics--prepare node)
  node)

(defun tui-physics--prepare (scene)
  "Return the expanded, validated form of SCENE."
  (let ((node (tui-physics-expand scene)))
    (tui-physics--validate-expanded node)
    node))

(defun tui-physics--validate-expanded (node)
  "Signal an error unless NODE is a structurally valid expanded scene."
  (let ((seen (make-hash-table :test #'equal)))
    (tui-physics-walk
     node
     (lambda (current)
       (let* ((key (tui-physics-node-key current))
              (props (tui-physics-node-props current)))
         (when key
           (when (gethash key seen)
             (error "Duplicate TUI node key: %S" key))
           (puthash key t seen))
         (when (and (plist-get props :focusable) (null key))
           (error "Focusable TUI node requires a stable :key"))
         (dolist (property '(:width :height))
           (tui-physics--validate-dimension current property))
         (dolist (property '(:min-width :max-width :min-height :max-height
                             :gap :padding :grow))
           (let ((value (plist-get props property)))
             (unless (or (null value) (tui-physics--nonnegative-integer-p value))
               (error "%s must be a non-negative integer on node %S"
                      property key))))
         (dolist (bounds '((:min-width . :max-width)
                           (:min-height . :max-height)))
           (let ((minimum (plist-get props (car bounds)))
                 (maximum (plist-get props (cdr bounds))))
             (when (and minimum maximum (> minimum maximum))
               (error "%s exceeds %s on node %S"
                      (car bounds) (cdr bounds) key)))))))))

(defun tui-physics-rect (x y width height)
  "Create a cell rectangle at X,Y with WIDTH and HEIGHT."
  (unless (and (integerp x) (integerp y)
               (tui-physics--nonnegative-integer-p width)
               (tui-physics--nonnegative-integer-p height))
    (error "Invalid TUI rectangle: %S %S %S %S" x y width height))
  (tui-physics--rect-create :x x :y y :width width :height height))

(defun tui-physics-rect-intersection (left right)
  "Return the intersection rectangle of LEFT and RIGHT."
  (let* ((x (max (tui-physics-rect-x left) (tui-physics-rect-x right)))
         (y (max (tui-physics-rect-y left) (tui-physics-rect-y right)))
         (far-x (min (+ (tui-physics-rect-x left) (tui-physics-rect-width left))
                     (+ (tui-physics-rect-x right) (tui-physics-rect-width right))))
         (far-y (min (+ (tui-physics-rect-y left) (tui-physics-rect-height left))
                     (+ (tui-physics-rect-y right) (tui-physics-rect-height right)))))
    (tui-physics-rect x y (max 0 (- far-x x)) (max 0 (- far-y y)))))

(defun tui-physics--padding (node)
  "Return uniform cell padding for NODE."
  (or (plist-get (tui-physics-node-props node) :padding) 0))

(defun tui-physics--gap (node)
  "Return child gap for NODE."
  (or (plist-get (tui-physics-node-props node) :gap) 0))

(defun tui-physics--text-size (text)
  "Return intrinsic WIDTH . HEIGHT for TEXT without wrapping."
  (let* ((lines (split-string (or text "") "\n" nil))
         (height (max 1 (length lines)))
         (width 0))
    (dolist (line lines)
      (setq width (max width (string-width line))))
    (cons width height)))

(defun tui-physics--clamp-dimension (node axis value)
  "Clamp VALUE for NODE along AXIS using min/max constraints."
  (let* ((props (tui-physics-node-props node))
         (min-key (if (eq axis 'width) :min-width :min-height))
         (max-key (if (eq axis 'width) :max-width :max-height))
         (minimum (or (plist-get props min-key) 0))
         (maximum (plist-get props max-key)))
    (max minimum (if maximum (min maximum value) value))))

(defun tui-physics--intrinsic-size (node)
  "Return intrinsic WIDTH . HEIGHT for NODE before viewport constraints."
  (let* ((kind (tui-physics-node-kind node))
         (props (tui-physics-node-props node))
         (children (tui-physics-node-children node))
         (gap (tui-physics--gap node))
         (padding (tui-physics--padding node))
         (sizes (mapcar #'tui-physics--intrinsic-size children))
         width height)
    (pcase kind
      ('text
       (pcase-let ((`(,text-width . ,text-height)
                    (tui-physics--text-size (plist-get props :text))))
         (setq width text-width height text-height)))
      ('row
       (setq width (+ (cl-loop for size in sizes sum (car size))
                      (* gap (max 0 (1- (length sizes)))))
             height (cl-loop for size in sizes maximize (cdr size) into maximum
                             finally return (or maximum 0))))
      ('column
       (setq width (cl-loop for size in sizes maximize (car size) into maximum
                            finally return (or maximum 0))
             height (+ (cl-loop for size in sizes sum (cdr size))
                       (* gap (max 0 (1- (length sizes)))))))
      ('stack
       (setq width (cl-loop for size in sizes maximize (car size) into maximum
                            finally return (or maximum 0))
             height (cl-loop for size in sizes maximize (cdr size) into maximum
                             finally return (or maximum 0))))
      ('spacer
       (setq width 0 height 0))
      (_
       (let ((definition (tui-physics--find-kind kind)))
         (unless definition
           (error "Unsupported layout kind: %S" kind))
         (let ((size (funcall (tui-physics-kind-measure definition)
                              node sizes)))
           (unless (and (consp size)
                        (tui-physics--nonnegative-integer-p (car size))
                        (tui-physics--nonnegative-integer-p (cdr size)))
             (error "Kind %S measured an invalid size: %S" kind size))
           (setq width (car size) height (cdr size))))))
    (setq width (+ width (* 2 padding))
          height (+ height (* 2 padding)))
    (let ((width-spec (plist-get props :width))
          (height-spec (plist-get props :height)))
      (when (integerp width-spec)
        (setq width width-spec))
      (when (integerp height-spec)
        (setq height height-spec)))
    (cons (tui-physics--clamp-dimension node 'width width)
          (tui-physics--clamp-dimension node 'height height))))

(defun tui-physics-measure (node)
  "Return intrinsic WIDTH . HEIGHT for validated NODE."
  (tui-physics--intrinsic-size (tui-physics--prepare node)))

(defun tui-physics--axis-property (axis)
  "Return the dimension property for AXIS."
  (if (eq axis 'width) :width :height))

(defun tui-physics--axis-intrinsic (node axis)
  "Return intrinsic size for NODE along AXIS."
  (let ((size (tui-physics--intrinsic-size node)))
    (if (eq axis 'width) (car size) (cdr size))))

(defun tui-physics--axis-base (node axis)
  "Return the pre-grow basis for NODE along AXIS."
  (let* ((spec (plist-get (tui-physics-node-props node)
                          (tui-physics--axis-property axis)))
         (basis (cond ((integerp spec) spec)
                      ((eq spec 'fill) 0)
                      (t (tui-physics--axis-intrinsic node axis)))))
    (tui-physics--clamp-dimension node axis basis)))

(defun tui-physics--grow-weight (node axis)
  "Return NODE grow weight along AXIS."
  (let* ((props (tui-physics-node-props node))
         (explicit (plist-get props :grow))
         (spec (plist-get props (tui-physics--axis-property axis))))
    (or explicit (and (eq spec 'fill) 1) 0)))

(defun tui-physics--distribute (amount weights)
  "Split AMOUNT cells by WEIGHTS, handing remainders out in order."
  (let* ((total (apply #'+ weights))
         (shares (mapcar (lambda (weight)
                           (if (> total 0) (/ (* amount weight) total) 0))
                         weights))
         (left (if (> total 0) (- amount (apply #'+ shares)) 0)))
    ;; Fewer cells remain than there are positive weights, so one pass suffices.
    (cl-mapcar (lambda (share weight)
                 (if (and (> left 0) (> weight 0))
                     (progn (setq left (1- left)) (1+ share))
                   share))
               shares weights)))

(defun tui-physics--axis-allocations (children axis available gap)
  "Allocate AVAILABLE cells among CHILDREN along AXIS with GAP cells.

Intrinsic/fixed bases are conserved.  Positive remaining space is distributed
by :grow weight; a child that would exceed its maximum stops there and the rest
is shared among the others.  Overflow is not silently shrunk; descendants are
instead clipped by the bounded parent viewport."
  (let* ((sizes (mapcar (lambda (child) (tui-physics--axis-base child axis))
                        children))
         (weights (mapcar (lambda (child) (tui-physics--grow-weight child axis))
                          children))
         (available (- available (* gap (max 0 (1- (length children))))))
         (settled nil))
    (while (not settled)
      (let* ((remaining (max 0 (- available (apply #'+ sizes))))
             (grown (cl-mapcar #'+ sizes
                               (tui-physics--distribute remaining weights)))
             (bounded (cl-mapcar
                       (lambda (child size)
                         (tui-physics--clamp-dimension child axis size))
                       children grown)))
        (if (equal grown bounded)
            (setq sizes grown settled t)
          ;; Freeze the children that hit their maximum, then share again.
          (cl-loop for cell on sizes
                   for weight on weights
                   for size in grown
                   for limit in bounded
                   unless (= size limit)
                   do (setcar cell limit) (setcar weight 0)))))
    sizes))

(defun tui-physics--inner-rect (rect padding)
  "Return RECT reduced by uniform PADDING, or RECT itself when it is nil."
  (let* ((padding (or padding 0))
         (width (max 0 (- (tui-physics-rect-width rect) (* 2 padding))))
         (height (max 0 (- (tui-physics-rect-height rect) (* 2 padding)))))
    (tui-physics-rect (+ (tui-physics-rect-x rect) padding)
                      (+ (tui-physics-rect-y rect) padding)
                      width height)))

(defun tui-physics--cross-size (node axis available)
  "Return NODE size on cross AXIS within AVAILABLE cells."
  (let ((spec (plist-get (tui-physics-node-props node)
                         (tui-physics--axis-property axis))))
    (tui-physics--clamp-dimension
     node axis (if (integerp spec) spec available))))

(defun tui-physics--layout-node (node rect parent-clip)
  "Lay out NODE in RECT under PARENT-CLIP and return placements."
  (let* ((clip (tui-physics-rect-intersection rect parent-clip))
         (placement (tui-physics--placement-create
                     :key (tui-physics-node-key node)
                     :kind (tui-physics-node-kind node)
                     :rect rect
                     :clip clip
                     :props (copy-sequence (tui-physics-node-props node))))
         (children (tui-physics-node-children node))
         (kind (tui-physics-node-kind node))
         (inner (tui-physics--inner-rect rect (tui-physics--padding node)))
         (definition (tui-physics--find-kind kind))
         (result (list placement)))
    (pcase kind
      ((or 'text 'spacer)
       (when children
         (error "%S nodes cannot contain children" kind))
       (when (eq kind 'text)
         (setf (tui-physics-placement-content placement)
               (split-string (or (plist-get (tui-physics-node-props node) :text)
                                 "")
                             "\n"))))
      ('row
       (let* ((gap (tui-physics--gap node))
              (allocations (tui-physics--axis-allocations
                            children 'width (tui-physics-rect-width inner) gap))
              (x (tui-physics-rect-x inner)))
         (cl-mapc
          (lambda (child width)
            (let* ((height (tui-physics--cross-size
                            child 'height (tui-physics-rect-height inner)))
                   (child-rect (tui-physics-rect
                                x (tui-physics-rect-y inner) width height)))
              (setq result
                    (append result (tui-physics--layout-node child child-rect clip)))
              (setq x (+ x width gap))))
          children allocations)))
      ('column
       (let* ((gap (tui-physics--gap node))
              (allocations (tui-physics--axis-allocations
                            children 'height (tui-physics-rect-height inner) gap))
              (y (tui-physics-rect-y inner)))
         (cl-mapc
          (lambda (child height)
            (let* ((width (tui-physics--cross-size
                           child 'width (tui-physics-rect-width inner)))
                   (child-rect (tui-physics-rect
                                (tui-physics-rect-x inner) y width height)))
              (setq result
                    (append result (tui-physics--layout-node child child-rect clip)))
              (setq y (+ y height gap))))
          children allocations)))
      ('stack
       (dolist (child children)
         (let ((child-rect
                (tui-physics-rect
                 (tui-physics-rect-x inner)
                 (tui-physics-rect-y inner)
                 (tui-physics--cross-size child 'width
                                          (tui-physics-rect-width inner))
                 (tui-physics--cross-size child 'height
                                          (tui-physics-rect-height inner)))))
           (setq result
                 (append result (tui-physics--layout-node child child-rect clip))))))
      ((guard definition)
       (when (tui-physics-kind-paint definition)
         (setf (tui-physics-placement-content placement)
               (tui-physics--plugin-content definition node inner)))
       (when children
         (cl-mapc
          (lambda (child child-rect)
            (setq result
                  (append result (tui-physics--layout-node child child-rect clip))))
          children (tui-physics--plugin-rects definition node inner))))
      (_ (error "Unsupported layout kind: %S" kind)))
    result))

(defun tui-physics--plugin-content (definition node inner)
  "Return the rows DEFINITION paints for NODE inside INNER."
  (let ((rows (funcall (tui-physics-kind-paint definition) node
                       (tui-physics-rect-width inner)
                       (tui-physics-rect-height inner))))
    (unless (and (listp rows) (cl-every #'stringp rows))
      (error "Kind %S must paint a list of strings"
             (tui-physics-kind-name definition)))
    rows))

(defun tui-physics--plugin-rects (definition node inner)
  "Return the child rectangles DEFINITION assigns to NODE inside INNER."
  (let ((name (tui-physics-kind-name definition))
        (layout (tui-physics-kind-layout definition))
        (children (tui-physics-node-children node)))
    (unless layout
      (error "%S nodes cannot contain children" name))
    (let ((rects (funcall layout node inner
                          (mapcar #'tui-physics--intrinsic-size children))))
      (unless (and (listp rects)
                   (= (length rects) (length children))
                   (cl-every #'tui-physics-rect-p rects))
        (error "Kind %S must return one rectangle per child" name))
      rects)))

(defun tui-physics-layout (scene width height)
  "Lay out SCENE within a WIDTH by HEIGHT terminal-cell viewport.

The root is bound to the viewport.  Children may have larger physical extents,
but every placement carries an explicit clip rectangle inherited from its
ancestors.  The returned `tui-physics-frame' is pure data."
  (unless (and (tui-physics--nonnegative-integer-p width)
               (tui-physics--nonnegative-integer-p height))
    (error "Viewport dimensions must be non-negative integers"))
  (let ((scene (tui-physics--prepare scene))
        (viewport (tui-physics-rect 0 0 width height)))
    (tui-physics--frame-create
     :width width
     :height height
     :placements (tui-physics--layout-node scene viewport viewport))))

(defun tui-physics-frame-find (frame key)
  "Return the placement in FRAME identified by stable KEY, or nil."
  (cl-find-if (lambda (placement)
                (equal (tui-physics-placement-key placement) key))
              (tui-physics-frame-placements frame)))

(defun tui-physics-focus-order (scene)
  "Return stable keys for focusable nodes in deterministic SCENE order."
  (let (keys)
    (tui-physics-walk
     (tui-physics--prepare scene)
     (lambda (node)
       (let ((props (tui-physics-node-props node)))
         (when (and (plist-get props :focusable)
                    (not (plist-get props :disabled)))
           (push (tui-physics-node-key node) keys)))))
    (nreverse keys)))

(defun tui-physics-focus-next (scene current &optional direction)
  "Return the next focus key in SCENE after CURRENT.

DIRECTION is `forward' or `backward' and defaults to `forward'.  Navigation
wraps.  When CURRENT is nil or absent, choose the first/last eligible key."
  (let* ((order (tui-physics-focus-order scene))
         (count (length order))
         (backward (eq direction 'backward)))
    (when (> count 0)
      (let ((position (cl-position current order :test #'equal)))
        (if position
            (nth (mod (+ position (if backward -1 1)) count) order)
          (if backward (car (last order)) (car order)))))))

(defun tui-physics-key-impulse (key &optional at)
  "Return an input impulse for KEY at optional logical time AT."
  (tui-physics-impulse 'key key at))

(defun tui-physics-tick-impulse (at delta)
  "Return a tick impulse at logical time AT advancing by DELTA.

AT and DELTA are application-defined numbers; the core never reads wall-clock
time itself, which keeps transitions reproducible."
  (unless (and (numberp at) (numberp delta) (>= delta 0))
    (error "Tick requires numeric AT and non-negative DELTA"))
  (tui-physics-impulse 'tick (list :delta delta) at))

(defun tui-physics-dispatch (state impulse reducer)
  "Apply IMPULSE to STATE through pure application REDUCER.

REDUCER is called with STATE and IMPULSE and must return a `tui-physics-update'.
The toolkit does not execute effects; an outer runtime may interpret them after
the transition, keeping IO and asynchronous work outside the deterministic core."
  (unless (tui-physics-impulse-p impulse)
    (error "Expected a TUI physics impulse"))
  (let ((update (funcall reducer state impulse)))
    (unless (tui-physics-update-p update)
      (error "Reducer must return a `tui-physics-update'"))
    (unless (cl-every #'tui-physics-effect-p
                      (or (tui-physics-update-effects update) nil))
      (error "Update effects must be `tui-physics-effect' values"))
    update))

(defun tui-physics--grid (width height)
  "Create a grid of WIDTH columns and HEIGHT rows of space characters."
  (let ((grid (make-vector height nil)))
    (dotimes (y height)
      (aset grid y (make-string width ?\s)))
    grid))

(defun tui-physics--clip-contains-p (clip x y)
  "Return non-nil if cell X,Y is inside CLIP."
  (and (>= x (tui-physics-rect-x clip))
       (< x (+ (tui-physics-rect-x clip) (tui-physics-rect-width clip)))
       (>= y (tui-physics-rect-y clip))
       (< y (+ (tui-physics-rect-y clip) (tui-physics-rect-height clip)))))

(defun tui-physics--paint-placement (grid faces placement)
  "Paint PLACEMENT into the character GRID and the parallel FACES grid.

Later placements overwrite earlier cells, giving `stack' a deterministic
occlusion order.  Text without a face keeps the face already below it, while
:fill-char resets it.  This minimal backend accepts only display-width-one
glyphs so one Lisp character always corresponds to exactly one terminal cell."
  (let* ((rect (tui-physics-placement-rect placement))
         (clip (tui-physics-placement-clip placement))
         (props (tui-physics-placement-props placement))
         (fill (plist-get props :fill-char))
         (face (plist-get props :face)))
    (when (or fill face)
      (when fill
        (unless (and (characterp fill) (= (char-width fill) 1))
          (error ":fill-char must occupy exactly one display cell")))
      (dotimes (dy (tui-physics-rect-height clip))
        (dotimes (dx (tui-physics-rect-width clip))
          (let ((x (+ (tui-physics-rect-x clip) dx))
                (y (+ (tui-physics-rect-y clip) dy)))
            (when fill
              (aset (aref grid y) x fill))
            (aset (aref faces y) x face)))))
    (let* ((inner (tui-physics--inner-rect rect (plist-get props :padding)))
           (visible (tui-physics-rect-intersection inner clip))
           (y (tui-physics-rect-y inner)))
      (dolist (row (tui-physics-placement-content placement))
        (dotimes (index (length row))
          (let ((character (aref row index))
                (x (+ (tui-physics-rect-x inner) index)))
            (unless (= (char-width character) 1)
              (error "Text projection currently requires display-width-one glyphs"))
            (when (tui-physics--clip-contains-p visible x y)
              (aset (aref grid y) x character)
              (let ((own (get-text-property index 'face row)))
                (when own
                  (aset (aref faces y) x own))))))
        (setq y (1+ y))))))

(defun tui-physics--style-row (row faces)
  "Return ROW with the per-cell vector FACES applied as text properties."
  (let ((start 0)
        (width (length row)))
    (while (< start width)
      (let ((face (aref faces start))
            (end (1+ start)))
        (while (and (< end width) (equal face (aref faces end)))
          (setq end (1+ end)))
        (when face
          (put-text-property start end 'face face row))
        (setq start end))))
  row)

(defun tui-physics-render-frame-string (frame &optional styled)
  "Project FRAME to deterministic fixed-cell text.
The result carries `face' text properties only when STYLED is non-nil."
  (let* ((width (tui-physics-frame-width frame))
         (height (tui-physics-frame-height frame))
         (grid (tui-physics--grid width height))
         (faces (make-vector height nil)))
    (dotimes (y height)
      (aset faces y (make-vector width nil)))
    (dolist (placement (tui-physics-frame-placements frame))
      (tui-physics--paint-placement grid faces placement))
    (mapconcat #'identity
               (if styled
                   (cl-mapcar #'tui-physics--style-row grid faces)
                 (append grid nil))
               "\n")))

(defun tui-physics-render-string (scene width height)
  "Lay out SCENE in WIDTH by HEIGHT cells and return its text projection."
  (tui-physics-render-frame-string (tui-physics-layout scene width height)))

(defun tui-physics-render-buffer (scene width height &optional buffer)
  "Project SCENE into BUFFER using an explicit WIDTH by HEIGHT viewport.

Return the generated `tui-physics-frame'.  BUFFER defaults to the current
buffer.  This backend stores only the last projected frame as buffer metadata;
application state remains owned by the caller."
  (let* ((target (or buffer (current-buffer)))
         (frame (tui-physics-layout scene width height))
         (text (tui-physics-render-frame-string frame t)))
    (with-current-buffer target
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert text)
        (goto-char (point-min))
        ;; Entering a mode kills local variables, so do it only once.
        (unless (derived-mode-p 'special-mode)
          (special-mode))
        (setq-local truncate-lines t)
        (setq-local tui-physics-buffer-frame frame)))
    frame))

(provide 'tui-physics)

;;; tui-physics.el ends here
