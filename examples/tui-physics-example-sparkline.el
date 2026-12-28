;;; tui-physics-example-sparkline.el --- Plugin adding a node kind -*- lexical-binding: t; -*-

;;; Commentary:

;; A complete third-party plugin with a single leaf kind:
;;
;;   (tui-physics-node :kind 'sparkline :props '(:values (1 5 3) :max 10))
;;
;; It paints a column chart of the most recent values, one cell per value.
;; Without :max, the largest visible value fills the full height.

;;; Code:

(require 'cl-lib)
(require 'tui-physics)

(defun tui-physics-example-sparkline--values (node)
  "Return the values of the sparkline NODE."
  (plist-get (tui-physics-node-props node) :values))

(defun tui-physics-example-sparkline--validate (node)
  "Signal an error unless the sparkline NODE has non-negative values."
  (unless (cl-every (lambda (value) (and (numberp value) (>= value 0)))
                    (tui-physics-example-sparkline--values node))
    (error "Sparkline :values must be non-negative numbers")))

(defun tui-physics-example-sparkline--measure (node _sizes)
  "Return the intrinsic size of the sparkline NODE."
  (cons (length (tui-physics-example-sparkline--values node)) 4))

(defun tui-physics-example-sparkline--paint (node width height)
  "Paint the sparkline NODE in WIDTH by HEIGHT cells."
  (let* ((values (last (tui-physics-example-sparkline--values node) width))
         (limit (or (plist-get (tui-physics-node-props node) :max)
                    (apply #'max 0 values))))
    (cl-loop for level from height downto 1
             collect
             (mapconcat
              (lambda (value)
                (if (and (> limit 0)
                         (>= (round (* height (/ (float value) limit))) level))
                    "#"
                  " "))
              values ""))))

(defconst tui-physics-example-sparkline-plugin
  (tui-physics-plugin
   :name 'sparkline
   :version "1.0"
   :kinds (list (tui-physics-kind
                 'sparkline
                 :validate #'tui-physics-example-sparkline--validate
                 :measure #'tui-physics-example-sparkline--measure
                 :paint #'tui-physics-example-sparkline--paint)))
  "Plugin providing the `sparkline' kind.")

(provide 'tui-physics-example-sparkline)

;;; tui-physics-example-sparkline.el ends here
