;;; tui-physics-app.el --- Interactive runtime for TUI Physics -*- lexical-binding: t; -*-

;; Copyright (C) 2026

;; Author: tui-physics.el contributors

;;; Commentary:

;; An optional outer runtime for the pure core in `tui-physics'.  An app joins
;; an initial state, a view (state -> scene) and a reducer (state, impulse ->
;; update).  The runtime turns keys and timers into impulses, commits the state
;; returned by the reducer, runs the requested effects, and projects the view
;; into a buffer.
;;
;; Effects are run by handlers contributed by plugins.  A handler receives the
;; app and the effect payload, and reports results by sending further impulses
;; with `tui-physics-app-send', either immediately or later.

;;; Code:

(require 'cl-lib)
(require 'tui-physics)

(cl-defstruct (tui-physics-app
               (:constructor tui-physics--app-create))
  "A running or runnable application.  See function `tui-physics-app'."
  name state view reducer registry tick-interval quit-keys width height
  ;; Runtime bookkeeping, owned by this file.
  buffer live busy queue cleanups (clock 0))

(defvar-local tui-physics-app-current nil
  "The app projected into the current buffer.")

;;;; Built-in effects

(defun tui-physics-app--message (_app text)
  "Show TEXT in the echo area."
  (message "%s" text))

(defun tui-physics-app--quit (app _payload)
  "Stop APP and bury its buffer."
  (tui-physics-app-quit app))

(defun tui-physics-app--after (app payload)
  "Send APP an impulse later, as described by PAYLOAD.
PAYLOAD is a plist of :delay in seconds and the :impulse to send."
  (let ((timer (run-at-time (plist-get payload :delay) nil
                            #'tui-physics-app-send
                            app (plist-get payload :impulse))))
    (tui-physics-app-add-cleanup app (lambda () (cancel-timer timer)))))

(defconst tui-physics-app-effects-plugin
  (tui-physics-plugin
   :name 'app-effects
   :effects '((message . tui-physics-app--message)
              (quit . tui-physics-app--quit)
              (after . tui-physics-app--after)))
  "Effects available to every app: `message', `quit' and `after'.")

;;;; Construction

(defun tui-physics-app (&rest declaration)
  "Create an app from the property list DECLARATION, without starting it.

  :name           string used for the buffer name (required);
  :state          initial application state;
  :view           function of STATE returning a scene (required);
  :reducer        function of STATE and IMPULSE returning a
                  `tui-physics-update' (required);
  :plugins        plugins available to this app only, in addition to those in
                  `tui-physics-active-registry';
  :tick-interval  seconds between tick impulses, or nil for none;
  :quit-keys      key descriptions that quit, by default (\"q\");
  :width, :height fixed viewport size; the default follows the window."
  (dolist (property '(:name :view :reducer))
    (unless (plist-get declaration property)
      (error "TUI app requires %s" property)))
  (let ((registry (apply #'tui-physics-registry-add
                         tui-physics-active-registry
                         tui-physics-app-effects-plugin
                         (plist-get declaration :plugins)))
        (reducer (plist-get declaration :reducer)))
    ;; The first plugin ends up outermost and sees each impulse first.
    (dolist (plugin (reverse (tui-physics-registry-plugins registry)))
      (when (tui-physics-plugin-wrap-reducer plugin)
        (setq reducer (funcall (tui-physics-plugin-wrap-reducer plugin)
                               reducer))))
    (tui-physics--app-create
     :name (plist-get declaration :name)
     :state (plist-get declaration :state)
     :view (plist-get declaration :view)
     :reducer reducer
     :registry registry
     :tick-interval (plist-get declaration :tick-interval)
     :quit-keys (if (plist-member declaration :quit-keys)
                    (plist-get declaration :quit-keys)
                  '("q"))
     :width (plist-get declaration :width)
     :height (plist-get declaration :height))))

;;;; Transitions

(defun tui-physics-app-add-cleanup (app function)
  "Arrange for FUNCTION to be called without arguments when APP stops."
  (push function (tui-physics-app-cleanups app)))

(defun tui-physics-app--run-effect (app effect)
  "Run EFFECT for APP.
A failing or unknown effect is reported and becomes an `effect-error' impulse,
so that the reducer can react and the remaining effects still run."
  (let ((type (tui-physics-effect-type effect)))
    (condition-case err
        (let ((handler (cdr (assq type (tui-physics-registry-effects
                                        (tui-physics-app-registry app))))))
          (unless handler
            (error "No handler for effect %S" type))
          (funcall handler app (tui-physics-effect-payload effect)))
      (error
       (message "TUI effect %S failed: %s" type (error-message-string err))
       (tui-physics-app-send
        app (tui-physics-impulse 'effect-error (list :type type :error err)))))))

(defun tui-physics-app--step (app impulse)
  "Reduce one IMPULSE in APP, commit the state, then run its effects."
  (let ((update (tui-physics-dispatch (tui-physics-app-state app) impulse
                                      (tui-physics-app-reducer app))))
    (setf (tui-physics-app-state app) (tui-physics-update-state update))
    (dolist (effect (tui-physics-update-effects update))
      (when (tui-physics-app-live app)
        (tui-physics-app--run-effect app effect)))))

(defun tui-physics-app-send (app impulse)
  "Deliver IMPULSE to APP and redraw it.
Impulses sent while another is being processed are queued in order.  Sending to
a stopped app does nothing, so late asynchronous results are harmless."
  (unless (tui-physics-impulse-p impulse)
    (error "Expected a TUI physics impulse"))
  (when (tui-physics-app-live app)
    (setf (tui-physics-app-queue app)
          (append (tui-physics-app-queue app) (list impulse)))
    (unless (tui-physics-app-busy app)
      (setf (tui-physics-app-busy app) t)
      (unwind-protect
          (tui-physics-with-registry (tui-physics-app-registry app)
            (while (and (tui-physics-app-live app) (tui-physics-app-queue app))
              (tui-physics-app--step app (pop (tui-physics-app-queue app)))))
        (setf (tui-physics-app-busy app) nil))
      (tui-physics-app-render app)))
  nil)

;;;; Projection

(defun tui-physics-app--viewport (app)
  "Return the (WIDTH . HEIGHT) available to APP."
  (let ((window (get-buffer-window (tui-physics-app-buffer app) t)))
    (cons (or (tui-physics-app-width app)
              (and window (window-max-chars-per-line window))
              80)
          (or (tui-physics-app-height app)
              (and window (window-body-height window))
              24))))

(defun tui-physics-app-render (app)
  "Project the current state of APP into its buffer, if it is live."
  (when (and (tui-physics-app-live app)
             (buffer-live-p (tui-physics-app-buffer app)))
    (let ((viewport (tui-physics-app--viewport app)))
      (tui-physics-with-registry (tui-physics-app-registry app)
        (tui-physics-render-buffer
         (funcall (tui-physics-app-view app) (tui-physics-app-state app))
         (car viewport) (cdr viewport) (tui-physics-app-buffer app))))))

(defun tui-physics-app--resize (window)
  "Redraw the app shown in WINDOW after a size change."
  (let ((app (buffer-local-value 'tui-physics-app-current
                                 (window-buffer window))))
    (when app
      (tui-physics-app-render app))))

;;;; Input

(defvar tui-physics-app-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map [remap self-insert-command] #'tui-physics-app-key)
    (cl-loop for character from ?\s to ?~
             do (define-key map (vector character) #'tui-physics-app-key))
    (dolist (key '("TAB" "<backtab>" "RET" "DEL" "<up>" "<down>" "<left>"
                   "<right>" "<home>" "<end>" "<prior>" "<next>"
                   "<deletechar>"))
      (define-key map (kbd key) #'tui-physics-app-key))
    (define-key map (kbd "C-c C-q") #'tui-physics-app-quit)
    map)
  "Keymap for `tui-physics-app-mode'.")

(define-derived-mode tui-physics-app-mode special-mode "TUI"
  "Major mode for buffers projecting a TUI Physics app.

\\{tui-physics-app-mode-map}"
  (setq-local cursor-type nil)
  (buffer-disable-undo)
  (add-hook 'window-size-change-functions #'tui-physics-app--resize nil t)
  (add-hook 'kill-buffer-hook #'tui-physics-app-stop nil t))

(defun tui-physics-app-key ()
  "Send the key that invoked this command to the current app.
The impulse payload is a key description string such as \"a\", \"RET\" or
\"<up>\"."
  (interactive)
  (let ((app tui-physics-app-current)
        (key (key-description (vector last-command-event))))
    (cond
     ((not (and app (tui-physics-app-live app)))
      (user-error "No running TUI app in this buffer"))
     ((member key (tui-physics-app-quit-keys app))
      (tui-physics-app-quit app))
     (t
      (tui-physics-app-send
       app (tui-physics-key-impulse key (tui-physics-app-clock app)))))))

;;;; Lifecycle

(defun tui-physics-app--tick (app)
  "Advance the logical clock of APP by one interval.
A failing tick stops the app instead of failing again at every interval."
  (let ((interval (tui-physics-app-tick-interval app)))
    (cl-incf (tui-physics-app-clock app) interval)
    (condition-case err
        (tui-physics-app-send
         app (tui-physics-tick-impulse (tui-physics-app-clock app) interval))
      (error
       (tui-physics-app-stop app)
       (signal (car err) (cdr err))))))

(defun tui-physics-app-start (app)
  "Start APP in its buffer without displaying it, and return the buffer.
An app already running in that buffer is stopped first."
  (when (tui-physics-app-live app)
    (error "TUI app is already running: %s" (tui-physics-app-name app)))
  (let ((buffer (get-buffer-create (format "*%s*" (tui-physics-app-name app)))))
    (with-current-buffer buffer
      (when tui-physics-app-current
        (tui-physics-app-stop tui-physics-app-current))
      (tui-physics-app-mode)
      (setq tui-physics-app-current app))
    (setf (tui-physics-app-buffer app) buffer
          (tui-physics-app-queue app) nil
          (tui-physics-app-live app) t)
    (condition-case err
        (progn
          (tui-physics-app-render app)
          (dolist (plugin (tui-physics-registry-plugins
                           (tui-physics-app-registry app)))
            (when (tui-physics-plugin-start plugin)
              (funcall (tui-physics-plugin-start plugin) app)))
          (when (and (tui-physics-app-live app)
                     (tui-physics-app-tick-interval app))
            (let* ((interval (tui-physics-app-tick-interval app))
                   (timer (run-at-time interval interval
                                       #'tui-physics-app--tick app)))
              (tui-physics-app-add-cleanup
               app (lambda () (cancel-timer timer))))))
      (error
       (tui-physics-app-stop app)
       (signal (car err) (cdr err))))
    buffer))

(defun tui-physics-app-run (app)
  "Start APP, display it in the selected window, and return it."
  (pop-to-buffer-same-window (tui-physics-app-start app))
  ;; Now that a window exists, project at its real size.
  (tui-physics-app-render app)
  app)

(defun tui-physics-app-stop (&optional app)
  "Stop APP, by default the one in the current buffer, and run its cleanups.
The final projection stays in the buffer."
  (let ((app (or app tui-physics-app-current)))
    (when (and app (tui-physics-app-live app))
      (setf (tui-physics-app-live app) nil)
      (while (tui-physics-app-cleanups app)
        (with-demoted-errors "TUI cleanup failed: %S"
          (funcall (pop (tui-physics-app-cleanups app))))))))

(defun tui-physics-app-quit (&optional app)
  "Stop APP, by default the one in the current buffer, and bury its buffer."
  (interactive)
  (let ((app (or app tui-physics-app-current)))
    (unless app
      (user-error "No TUI app in this buffer"))
    (tui-physics-app-stop app)
    (let ((window (get-buffer-window (tui-physics-app-buffer app) t)))
      (when window
        (quit-window nil window)))))

(provide 'tui-physics-app)

;;; tui-physics-app.el ends here
