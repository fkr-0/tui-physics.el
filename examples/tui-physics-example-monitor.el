;;; tui-physics-example-monitor.el --- Live dashboard -*- lexical-binding: t; -*-

;;; Commentary:

;; A dashboard sampling Emacs and the system once per second.  Sampling is
;; impure, so each tick requests a `monitor-sample' effect; its handler sends
;; the reading back as an impulse.  The reducer and view stay deterministic.

;;; Code:

(require 'tui-physics)
(require 'tui-physics-app)
(require 'tui-physics-widgets)
(require 'tui-physics-example-sparkline)

(defconst tui-physics-example-monitor-history 200
  "Number of load samples to keep.")

(defun tui-physics-example-monitor--panel (key title child)
  "Return a panel with KEY and TITLE around CHILD."
  (tui-physics-node :kind 'panel :key key :props (list :title title)
                    :children (list child)))

(defun tui-physics-example-monitor--text (format-string &rest arguments)
  "Return a text node formatting FORMAT-STRING with ARGUMENTS."
  (tui-physics-node
   :kind 'text
   :props (list :text (apply #'format format-string arguments))))

(defun tui-physics-example-monitor-view (state)
  "Return the scene for STATE."
  (let ((loads (plist-get state :loads)))
    (tui-physics-node
     :kind 'column :key 'root
     :children
     (list
      (tui-physics-node
       :kind 'grid :key 'facts :props '(:columns 3 :gap 1)
       :children
       (list
        (tui-physics-example-monitor--panel
         'load "Load"
         (tui-physics-example-monitor--text
          "%.2f" (or (car (last loads)) 0)))
        (tui-physics-example-monitor--panel
         'buffers "Buffers"
         (tui-physics-example-monitor--text
          "%d" (or (plist-get state :buffers) 0)))
        (tui-physics-example-monitor--panel
         'uptime "Watching"
         (tui-physics-example-monitor--text
          "%ds" (plist-get state :elapsed)))))
      (tui-physics-node
       :kind 'panel :key 'history :props '(:title "Load history" :grow 1)
       :children
       (list (tui-physics-node :kind 'sparkline
                               :props (list :values loads :grow 1))))))))

(defun tui-physics-example-monitor-reducer (state impulse)
  "Return the update of STATE after IMPULSE."
  (let ((payload (tui-physics-impulse-payload impulse)))
    (pcase (tui-physics-impulse-type impulse)
      ('tick
       (tui-physics-update
        (plist-put (copy-sequence state) :elapsed
                   (+ (plist-get state :elapsed) (plist-get payload :delta)))
        nil (list (tui-physics-effect 'monitor-sample))))
      ('monitor-sample
       (tui-physics-update
        (list :elapsed (plist-get state :elapsed)
              :buffers (plist-get payload :buffers)
              :loads (last (append (plist-get state :loads)
                                   (list (plist-get payload :load)))
                           tui-physics-example-monitor-history))))
      (_ (tui-physics-update state)))))

(defun tui-physics-example-monitor--sample (app _payload)
  "Read system values and send them to APP."
  (tui-physics-app-send
   app (tui-physics-impulse
        'monitor-sample
        (list :load (car (load-average t))
              :buffers (length (buffer-list))))))

(defconst tui-physics-example-monitor-plugin
  (tui-physics-plugin
   :name 'monitor
   :requires '(widgets sparkline)
   :effects '((monitor-sample . tui-physics-example-monitor--sample))
   ;; Take a first reading immediately instead of waiting for a tick.
   :start (lambda (app) (tui-physics-example-monitor--sample app nil)))
  "Plugin that samples the system for the monitor.")

(defun tui-physics-example-monitor-app ()
  "Return a new monitor app."
  (tui-physics-app
   :name "TUI Monitor"
   :state '(:elapsed 0 :loads nil)
   :view #'tui-physics-example-monitor-view
   :reducer #'tui-physics-example-monitor-reducer
   :tick-interval 1
   :plugins (list tui-physics-widgets-plugin
                  tui-physics-example-sparkline-plugin
                  tui-physics-example-monitor-plugin)))

;;;###autoload
(defun tui-physics-example-monitor ()
  "Run the monitor example."
  (interactive)
  (tui-physics-app-run (tui-physics-example-monitor-app)))

(provide 'tui-physics-example-monitor)

;;; tui-physics-example-monitor.el ends here
