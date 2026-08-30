;;; demo.el --- Small executable TUI Physics demonstration -*- lexical-binding: t; -*-

;;; Commentary:

;; Evaluate `tui-physics-demo' to project a declarative dashboard into an Emacs
;; buffer.  The demo owns no mutable widget tree: it recreates scene data and
;; lets the TUI Physics backend derive the displayed cells.

;;; Code:

(require 'tui-physics)

(defun tui-physics-demo-scene ()
  "Return a practical declarative dashboard scene."
  (let* ((title
          (tui-physics-node
           :kind 'text :key 'title
           :props '(:text "TUI PHYSICS" :height 1)))
         (left
          (tui-physics-node
           :kind 'text :key 'left
           :props '(:text "[scene]\nidentity\nlayout\nfocus"
                    :width 12 :focusable t)))
         (panel
          (tui-physics-node
           :kind 'spacer :key 'panel :props '(:fill-char ?.)))
         (status
          (tui-physics-node
           :kind 'text :key 'status
           :props '(:text "pure core -> projection" :focusable t)))
         (right
          (tui-physics-node
           :kind 'stack :key 'right :props '(:grow 1)
           :children (list panel status)))
         (body
          (tui-physics-node
           :kind 'row :key 'body :props '(:gap 1 :grow 1)
           :children (list left right))))
    (tui-physics-node
     :kind 'column :key 'demo :props '(:gap 1)
     :children (list title body))))

;;;###autoload
(defun tui-physics-demo ()
  "Open an Emacs buffer containing a TUI Physics projection demo."
  (interactive)
  (let* ((buffer (get-buffer-create "*TUI Physics Demo*"))
         (window (display-buffer buffer))
         (width (max 24 (window-body-width window)))
         (height (max 8 (window-body-height window))))
    (tui-physics-render-buffer (tui-physics-demo-scene) width height buffer)
    (select-window window)))

(provide 'tui-physics-demo)

;;; demo.el ends here
