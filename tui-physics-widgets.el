;;; tui-physics-widgets.el --- Bundled widget plugin for TUI Physics -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: tui-physics.el contributors

;;; Commentary:

;; `tui-physics-widgets-plugin' adds five node kinds: `border', `panel',
;; `progress', `list' and `grid'.  It uses only the public plugin API, so it
;; doubles as a reference for writing plugins:
;;
;;   panel     a composite kind, using :expand
;;   progress  a leaf kind, using :measure and :paint
;;   grid      a container kind, using :measure and :layout
;;
;; Loading this file registers nothing.  Pass the plugin to `tui-physics-app',
;; or call `tui-physics-register-plugin'.

;;; Code:

(require 'cl-lib)
(require 'tui-physics)

(defun tui-physics-widgets--get (node property &optional default)
  "Return PROPERTY of NODE, or DEFAULT when it is nil."
  (or (plist-get (tui-physics-node-props node) property) default))

(defun tui-physics-widgets--fit (text width)
  "Return TEXT truncated or space-padded to exactly WIDTH characters."
  (if (>= (length text) width)
      (substring text 0 width)
    (concat text (make-string (- width (length text)) ?\s))))

;;;; border and panel

(defun tui-physics-widgets--paint-border (node width height)
  "Paint the border NODE at WIDTH by HEIGHT cells."
  (if (or (< width 2) (< height 2))
      nil
    (let* ((title (tui-physics-widgets--get node :title))
           (inner (- width 2))
           (edge (concat "+" (make-string inner ?-) "+"))
           (label (and title (> inner 2)
                       (let ((text (concat " " title " ")))
                         (substring text 0 (min inner (length text))))))
           (top (if label
                    (concat "+" label
                            (make-string (- inner (length label)) ?-) "+")
                  edge)))
      (append (list top)
              (make-list (- height 2)
                         (concat "|" (make-string inner ?\s) "|"))
              (list edge)))))

(defun tui-physics-widgets--expand-panel (node)
  "Expand the panel NODE to a border around a column of its children."
  (tui-physics-node
   :kind 'stack
   :children
   (list (tui-physics-node
          :kind 'border
          :props (list :title (tui-physics-widgets--get node :title)))
         (tui-physics-node
          :kind 'column
          :props (list :padding (1+ (tui-physics-widgets--get node :padding 0))
                       :gap (tui-physics-widgets--get node :gap 0))
          :children (tui-physics-node-children node)))))

;;;; progress

(defun tui-physics-widgets--validate-progress (node)
  "Signal an error unless the progress NODE has a :value from 0 to 1."
  (let ((value (tui-physics-widgets--get node :value 0)))
    (unless (and (numberp value) (<= 0 value 1))
      (error "Progress :value must be a number from 0 to 1: %S" value))))

(defun tui-physics-widgets--paint-progress (node width height)
  "Paint the progress NODE as a bar of WIDTH by HEIGHT cells."
  (let* ((filled (round (* width (tui-physics-widgets--get node :value 0))))
         (row (concat (make-string filled ?#)
                      (make-string (- width filled) ?-))))
    (make-list height row)))

;;;; list

(defun tui-physics-widgets--validate-list (node)
  "Signal an error unless the list NODE has well-formed items."
  (unless (cl-every #'stringp (tui-physics-widgets--get node :items))
    (error "List :items must be strings"))
  (let ((selected (tui-physics-widgets--get node :selected)))
    (unless (or (null selected) (natnump selected))
      (error "List :selected must be a non-negative index: %S" selected))))

(defun tui-physics-widgets--measure-list (node _sizes)
  "Return the intrinsic size of the list NODE."
  (let ((items (tui-physics-widgets--get node :items)))
    (cons (+ 2 (apply #'max 0 (mapcar #'length items)))
          (length items))))

(defun tui-physics-widgets--paint-list (node width height)
  "Paint the rows of the list NODE that fit in WIDTH by HEIGHT cells.
The visible rows scroll just far enough to show the selected item."
  (let* ((items (tui-physics-widgets--get node :items))
         (selected (tui-physics-widgets--get node :selected))
         (offset (max 0 (- (1+ (min (or selected 0) (1- (length items))))
                           height))))
    (cl-loop for item in (nthcdr offset items)
             for index from offset
             repeat height
             collect
             (let ((current (eql index selected)))
               (propertize
                (tui-physics-widgets--fit
                 (concat (if current "> " "  ") item) width)
                'face (and current
                           (tui-physics-widgets--get
                            node :selected-face 'highlight)))))))

;;;; grid

(defun tui-physics-widgets--validate-grid (node)
  "Signal an error unless the grid NODE has a positive column count."
  (let ((columns (tui-physics-widgets--get node :columns 2)))
    (unless (and (integerp columns) (> columns 0))
      (error "Grid :columns must be a positive integer: %S" columns))))

(defun tui-physics-widgets--grid-row-heights (sizes columns)
  "Return the height of each grid row for child SIZES in COLUMNS columns."
  (cl-loop for row on sizes by (lambda (rest) (nthcdr columns rest))
           collect (cl-loop for size in row repeat columns
                            maximize (cdr size))))

(defun tui-physics-widgets--measure-grid (node sizes)
  "Return the intrinsic size of the grid NODE with child SIZES."
  (let* ((columns (tui-physics-widgets--get node :columns 2))
         (gap (tui-physics-widgets--get node :gap 0))
         (heights (tui-physics-widgets--grid-row-heights sizes columns)))
    (cons (+ (* columns (apply #'max 0 (mapcar #'car sizes)))
             (* gap (1- columns)))
          (+ (apply #'+ heights)
             (* gap (max 0 (1- (length heights))))))))

(defun tui-physics-widgets--layout-grid (node inner sizes)
  "Place children of the grid NODE with SIZES in equal columns inside INNER."
  (let* ((columns (tui-physics-widgets--get node :columns 2))
         (gap (tui-physics-widgets--get node :gap 0))
         (width (max 0 (/ (- (tui-physics-rect-width inner)
                             (* gap (1- columns)))
                          columns)))
         (y (tui-physics-rect-y inner))
         (index 0)
         rects)
    (dolist (height (tui-physics-widgets--grid-row-heights sizes columns))
      (dotimes (column columns)
        (when (< index (length sizes))
          (push (tui-physics-rect (+ (tui-physics-rect-x inner)
                                     (* column (+ width gap)))
                                  y width height)
                rects)
          (cl-incf index)))
      (cl-incf y (+ height gap)))
    (nreverse rects)))

;;;; Plugin

(defconst tui-physics-widgets-plugin
  (tui-physics-plugin
   :name 'widgets
   :version "0.1.0"
   :kinds
   (list
    (tui-physics-kind 'border
                      :measure (lambda (_node _sizes) (cons 2 2))
                      :paint #'tui-physics-widgets--paint-border)
    (tui-physics-kind 'panel
                      :expand #'tui-physics-widgets--expand-panel)
    (tui-physics-kind 'progress
                      :validate #'tui-physics-widgets--validate-progress
                      :measure (lambda (_node _sizes) (cons 10 1))
                      :paint #'tui-physics-widgets--paint-progress)
    (tui-physics-kind 'list
                      :validate #'tui-physics-widgets--validate-list
                      :measure #'tui-physics-widgets--measure-list
                      :paint #'tui-physics-widgets--paint-list)
    (tui-physics-kind 'grid
                      :validate #'tui-physics-widgets--validate-grid
                      :measure #'tui-physics-widgets--measure-grid
                      :layout #'tui-physics-widgets--layout-grid)))
  "Plugin providing the `border', `panel', `progress', `list' and `grid' kinds.")

(provide 'tui-physics-widgets)

;;; tui-physics-widgets.el ends here
