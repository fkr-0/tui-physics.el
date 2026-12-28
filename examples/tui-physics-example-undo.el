;;; tui-physics-example-undo.el --- Plugin wrapping any reducer -*- lexical-binding: t; -*-

;;; Commentary:

;; A plugin that adds undo to an app without changing its reducer.  Pressing
;; the undo key restores the state before the last change.
;;
;; History lives in a closure created for each app, so two apps using the
;; plugin never share it.  Only state is restored; effects that already ran,
;; such as writing a file, are not reversed.

;;; Code:

(require 'seq)
(require 'tui-physics)

(defun tui-physics-example-undo-plugin (key &optional limit)
  "Return a plugin that undoes the last state change when KEY is pressed.
KEY is a key description.  Keep at most LIMIT states, 100 by default."
  (let ((limit (or limit 100)))
    (tui-physics-plugin
     :name 'undo
     :version "1.0"
     :wrap-reducer
     (lambda (reducer)
       (let (history)
         (lambda (state impulse)
           (if (and (eq (tui-physics-impulse-type impulse) 'key)
                    (equal (tui-physics-impulse-payload impulse) key))
               (tui-physics-update (if history (pop history) state))
             (let ((update (funcall reducer state impulse)))
               (unless (equal state (tui-physics-update-state update))
                 (setq history (seq-take (cons state history) limit)))
               update))))))))

(provide 'tui-physics-example-undo)

;;; tui-physics-example-undo.el ends here
