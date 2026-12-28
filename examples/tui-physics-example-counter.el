;;; tui-physics-example-counter.el --- Smallest interactive app -*- lexical-binding: t; -*-

;;; Commentary:

;; State is one integer.  Run M-x tui-physics-example-counter, then press + and
;; - to change it, or q to quit.

;;; Code:

(require 'tui-physics)
(require 'tui-physics-app)

(defun tui-physics-example-counter-view (count)
  "Return the scene for COUNT."
  (tui-physics-node
   :kind 'column :key 'root :props '(:padding 1 :gap 1)
   :children
   (list (tui-physics-node :kind 'text :key 'count
                           :props (list :text (format "Count: %d" count)
                                        :face 'bold))
         (tui-physics-node :kind 'text :key 'help
                           :props '(:text "+ add   - subtract   q quit")))))

(defun tui-physics-example-counter-reducer (count impulse)
  "Return the update of COUNT after IMPULSE."
  (tui-physics-update
   (pcase (tui-physics-impulse-payload impulse)
     ("+" (1+ count))
     ("-" (1- count))
     (_ count))))

(defun tui-physics-example-counter-app ()
  "Return a new counter app."
  (tui-physics-app :name "TUI Counter"
                   :state 0
                   :view #'tui-physics-example-counter-view
                   :reducer #'tui-physics-example-counter-reducer))

;;;###autoload
(defun tui-physics-example-counter ()
  "Run the counter example."
  (interactive)
  (tui-physics-app-run (tui-physics-example-counter-app)))

(provide 'tui-physics-example-counter)

;;; tui-physics-example-counter.el ends here
