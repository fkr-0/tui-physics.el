;;; tui-physics-example-bounce.el --- Animation on a custom layout -*- lexical-binding: t; -*-

;;; Commentary:

;; A ball bouncing in a box.  The plugin adds a `canvas' container that places
;; each child at its :x and :y properties.  Motion depends only on tick
;; impulses, so a given number of ticks always yields the same frame.
;;
;; SPC pauses and q quits.

;;; Code:

(require 'cl-lib)
(require 'tui-physics)
(require 'tui-physics-app)
(require 'tui-physics-widgets)

(defconst tui-physics-example-bounce-width 40 "Arena width in cells.")
(defconst tui-physics-example-bounce-height 12 "Arena height in cells.")

(defun tui-physics-example-bounce--layout-canvas (node inner sizes)
  "Place children of the canvas NODE with SIZES inside INNER."
  (cl-mapcar
   (lambda (child size)
     (let ((props (tui-physics-node-props child)))
       (tui-physics-rect (+ (tui-physics-rect-x inner) (plist-get props :x))
                         (+ (tui-physics-rect-y inner) (plist-get props :y))
                         (car size) (cdr size))))
   (tui-physics-node-children node) sizes))

(defconst tui-physics-example-bounce-plugin
  (tui-physics-plugin
   :name 'canvas
   :kinds (list (tui-physics-kind
                 'canvas
                 :measure (lambda (_node _sizes) (cons 0 0))
                 :layout #'tui-physics-example-bounce--layout-canvas)))
  "Plugin providing the absolutely positioned `canvas' kind.")

(defun tui-physics-example-bounce-view (state)
  "Return the scene for STATE."
  (tui-physics-node
   :kind 'column :key 'root
   :children
   (list
    (tui-physics-node
     :kind 'row
     :children
     (list
      (tui-physics-node
       :kind 'panel :key 'arena
       :props (list :title (if (plist-get state :paused) "Paused" "Bounce")
                    :width (+ 2 tui-physics-example-bounce-width)
                    :height (+ 2 tui-physics-example-bounce-height))
       :children
       (list (tui-physics-node
              :kind 'canvas :props '(:grow 1)
              :children
              (list (tui-physics-node
                     :kind 'text :key 'ball
                     :props (list :text "O" :face 'bold
                                  :x (plist-get state :x)
                                  :y (plist-get state :y)))))))))
    (tui-physics-node :kind 'text
                      :props '(:text "SPC pause   q quit")))))

(defun tui-physics-example-bounce--axis (position velocity size)
  "Move POSITION by VELOCITY within SIZE cells, reflecting at the edges.
Return the new (POSITION . VELOCITY)."
  (let ((next (+ position velocity)))
    (if (< -1 next size)
        (cons next velocity)
      (cons (- position velocity) (- velocity)))))

(defun tui-physics-example-bounce-reducer (state impulse)
  "Return the update of STATE after IMPULSE."
  (let ((paused (plist-get state :paused)))
    (tui-physics-update
     (cond
      ((and (eq (tui-physics-impulse-type impulse) 'tick) (not paused))
       (let ((x (tui-physics-example-bounce--axis
                 (plist-get state :x) (plist-get state :dx)
                 tui-physics-example-bounce-width))
             (y (tui-physics-example-bounce--axis
                 (plist-get state :y) (plist-get state :dy)
                 tui-physics-example-bounce-height)))
         (list :x (car x) :dx (cdr x) :y (car y) :dy (cdr y))))
      ((equal (tui-physics-impulse-payload impulse) "SPC")
       (plist-put (copy-sequence state) :paused (not paused)))
      (t state)))))

(defun tui-physics-example-bounce-app ()
  "Return a new bouncing ball app."
  (tui-physics-app
   :name "TUI Bounce"
   :state '(:x 0 :dx 1 :y 0 :dy 1)
   :view #'tui-physics-example-bounce-view
   :reducer #'tui-physics-example-bounce-reducer
   :tick-interval 0.05
   :plugins (list tui-physics-widgets-plugin
                  tui-physics-example-bounce-plugin)))

;;;###autoload
(defun tui-physics-example-bounce ()
  "Run the bouncing ball example."
  (interactive)
  (tui-physics-app-run (tui-physics-example-bounce-app)))

(provide 'tui-physics-example-bounce)

;;; tui-physics-example-bounce.el ends here
