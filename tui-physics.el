;;; tui-physics.el --- Declarative UI/TUI physics toolkit -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: tui-physics.el contributors
;; Version: 0.2.0
;; Package-Requires: ((emacs "29.1"))
;; Keywords: terminals, ui, tools
;; URL: https://example.invalid/tui-physics.el

;;; Commentary:

;; TUI Physics treats a terminal viewport as bounded physical space.  Programs
;; describe a scene; pure layout turns that scene into clipped placements; a
;; renderer projects those placements into cells.  Input and time are explicit
;; impulses passed to application reducers, while stable node keys model
;; identity and focus across frames.
;;
;; The package intentionally owns no application state and no renderer state.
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
  key kind rect clip props)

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

(defvar-local tui-physics-buffer-frame nil
  "Last `tui-physics-frame' projected into the current buffer.
This is projection metadata, never application state.")

(defun tui-physics-node (&rest declaration)
  "Create a declarative node from DECLARATION.

DECLARATION accepts :kind, :key, :props and :children.  :kind is required.
Layout primitives are `row', `column', `stack', `text' and `spacer'.  Structural
validation is deliberately separate from backend projection so applications can
construct and inspect scenes before rendering them."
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

(defun tui-physics-validate-scene (node)
  "Validate NODE as a renderer-independent scene and return NODE.

Keys are optional, but every non-nil key must be unique within a scene.  A
focusable node must have a key.  Physical size, gap, padding and grow values
must be non-negative integers; width and height may additionally be `fill'."
  (unless (tui-physics-node-p node)
    (error "Scene root must be a TUI node"))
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
                      (car bounds) (cdr bounds) key)))))))
    node))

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
       (error "Unsupported layout kind: %S" kind)))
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
  (tui-physics-validate-scene node)
  (tui-physics--intrinsic-size node))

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

(defun tui-physics--axis-allocations (children axis available gap)
  "Allocate AVAILABLE cells among CHILDREN along AXIS with GAP cells.

Intrinsic/fixed bases are conserved.  Positive remaining space is distributed
by :grow weight.  Overflow is not silently shrunk; descendants are instead
clipped by the bounded parent viewport."
  (let* ((bases (mapcar (lambda (child) (tui-physics--axis-base child axis))
                        children))
         (weights (mapcar (lambda (child) (tui-physics--grow-weight child axis))
                          children))
         (gap-total (* gap (max 0 (1- (length children)))))
         (remaining (max 0 (- available gap-total
                              (cl-loop for base in bases sum base))))
         (weight-total (cl-loop for weight in weights sum weight))
         (extras (make-list (length children) 0)))
    (when (> weight-total 0)
      (let ((distributed 0)
            (index 0))
        (dolist (weight weights)
          (let ((extra (/ (* remaining weight) weight-total)))
            (setf (nth index extras) extra)
            (setq distributed (+ distributed extra)
                  index (1+ index))))
        (let ((left (- remaining distributed))
              (cursor 0))
          (while (> left 0)
            (when (> (nth cursor weights) 0)
              (setf (nth cursor extras) (1+ (nth cursor extras)))
              (setq left (1- left)))
            (setq cursor (mod (1+ cursor) (length children)))))))
    (cl-mapcar #'+ bases extras)))

(defun tui-physics--inner-rect (node rect)
  "Return RECT reduced by NODE uniform padding."
  (let* ((padding (tui-physics--padding node))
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
         (inner (tui-physics--inner-rect node rect))
         (result (list placement)))
    (pcase kind
      ((or 'text 'spacer)
       (when children
         (error "%S nodes cannot contain children" kind)))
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
      (_ (error "Unsupported layout kind: %S" kind)))
    result))

(defun tui-physics-layout (scene width height)
  "Lay out SCENE within a WIDTH by HEIGHT terminal-cell viewport.

The root is bound to the viewport.  Children may have larger physical extents,
but every placement carries an explicit clip rectangle inherited from its
ancestors.  The returned `tui-physics-frame' is pure data."
  (unless (and (tui-physics--nonnegative-integer-p width)
               (tui-physics--nonnegative-integer-p height))
    (error "Viewport dimensions must be non-negative integers"))
  (tui-physics-validate-scene scene)
  (let ((viewport (tui-physics-rect 0 0 width height)))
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
  (tui-physics-validate-scene scene)
  (let (keys)
    (tui-physics-walk
     scene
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

(defun tui-physics--paint-placement (grid placement)
  "Paint PLACEMENT fill and text into GRID.

Later placements overwrite earlier cells, giving `stack' a deterministic
occlusion order.  This minimal backend accepts only display-width-one glyphs so
one Lisp character always corresponds to exactly one terminal cell."
  (let* ((rect (tui-physics-placement-rect placement))
         (clip (tui-physics-placement-clip placement))
         (props (tui-physics-placement-props placement))
         (fill (plist-get props :fill-char)))
    (when fill
      (unless (and (characterp fill) (= (char-width fill) 1))
        (error ":fill-char must occupy exactly one display cell"))
      (dotimes (dy (tui-physics-rect-height rect))
        (dotimes (dx (tui-physics-rect-width rect))
          (let ((x (+ (tui-physics-rect-x rect) dx))
                (y (+ (tui-physics-rect-y rect) dy)))
            (when (tui-physics--clip-contains-p clip x y)
              (aset (aref grid y) x fill))))))
    (when (eq (tui-physics-placement-kind placement) 'text)
      (let ((x (tui-physics-rect-x rect))
            (y (tui-physics-rect-y rect))
            (start-x (tui-physics-rect-x rect)))
        (dolist (character (string-to-list (or (plist-get props :text) "")))
          (if (= character ?\n)
              (setq x start-x y (1+ y))
            (unless (= (char-width character) 1)
              (error "Text projection currently requires display-width-one glyphs"))
            (when (tui-physics--clip-contains-p clip x y)
              (aset (aref grid y) x character))
            (setq x (1+ x))))))))

(defun tui-physics-render-frame-string (frame)
  "Project FRAME to deterministic fixed-cell text."
  (let ((grid (tui-physics--grid (tui-physics-frame-width frame)
                                 (tui-physics-frame-height frame))))
    (dolist (placement (tui-physics-frame-placements frame))
      (tui-physics--paint-placement grid placement))
    (mapconcat #'identity (append grid nil) "\n")))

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
         (text (tui-physics-render-frame-string frame)))
    (with-current-buffer target
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert text)
        (goto-char (point-min))
        (special-mode)
        (setq-local truncate-lines t)
        (setq-local tui-physics-buffer-frame frame)))
    frame))

(provide 'tui-physics)

;;; tui-physics.el ends here
