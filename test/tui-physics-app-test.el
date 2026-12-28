;;; tui-physics-app-test.el --- Tests for the runtime and examples -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'tui-physics-app)
(require 'tui-physics-example-counter)
(require 'tui-physics-example-todo)
(require 'tui-physics-example-monitor)
(require 'tui-physics-example-bounce)

(defmacro tui-physics-app-test--with (binding &rest body)
  "Start the app in BINDING, (VARIABLE APP), run BODY, then clean up."
  (declare (indent 1))
  `(let ((,(car binding) ,(cadr binding)))
     (unwind-protect
         (progn (tui-physics-app-start ,(car binding)) ,@body)
       (when (tui-physics-app-buffer ,(car binding))
         (kill-buffer (tui-physics-app-buffer ,(car binding)))))))

(defun tui-physics-app-test--log-app (reducer &rest options)
  "Return an app with a list state, an empty view, REDUCER and OPTIONS."
  (apply #'tui-physics-app
         :name " tui-app-test" :reducer reducer
         :view (lambda (_) (tui-physics-node :kind 'spacer))
         options))

(defun tui-physics-app-test--keys (app &rest keys)
  "Send KEYS to APP."
  (dolist (key keys)
    (tui-physics-app-send app (tui-physics-key-impulse key))))

(defun tui-physics-app-test--screen (app)
  "Return the text shown by APP."
  (with-current-buffer (tui-physics-app-buffer app) (buffer-string)))

;;;; Runtime

(ert-deftest tui-physics-app-key-command-and-quit-key ()
  (tui-physics-app-test--with (app (tui-physics-example-counter-app))
    (with-current-buffer (tui-physics-app-buffer app)
      (let ((last-command-event ?+)) (call-interactively #'tui-physics-app-key))
      (should (= (tui-physics-app-state app) 1))
      (should (string-match-p "Count: 1" (buffer-string)))
      (let ((last-command-event ?q)) (call-interactively #'tui-physics-app-key))
      (should-not (tui-physics-app-live app)))))

(ert-deftest tui-physics-app-keymap-reaches-keys-special-mode-binds ()
  (dolist (key '("q" "g" "1" "SPC" "DEL" "TAB" "<up>"))
    (should (eq (lookup-key tui-physics-app-mode-map (kbd key))
                #'tui-physics-app-key))))

(ert-deftest tui-physics-app-queues-impulses-sent-by-effects ()
  (let ((plugin (tui-physics-plugin
                 :name 'echo
                 :effects (list (cons 'echo
                                      (lambda (app payload)
                                        (tui-physics-app-send
                                         app (tui-physics-impulse payload))))))))
    (tui-physics-app-test--with
        (app (tui-physics-app-test--log-app
              (lambda (state impulse)
                (let ((type (tui-physics-impulse-type impulse)))
                  (tui-physics-update
                   (append state (list type)) nil
                   (when (eq type 'go)
                     (list (tui-physics-effect 'echo 'one)
                           (tui-physics-effect 'echo 'two))))))
              :plugins (list plugin)))
      (tui-physics-app-send app (tui-physics-impulse 'go))
      (should (equal (tui-physics-app-state app) '(go one two))))))

(ert-deftest tui-physics-app-turns-effect-failures-into-impulses ()
  (tui-physics-app-test--with
      (app (tui-physics-app-test--log-app
            (lambda (state impulse)
              (if (eq (tui-physics-impulse-type impulse) 'effect-error)
                  (tui-physics-update
                   (plist-get (tui-physics-impulse-payload impulse) :type))
                (tui-physics-update
                 state nil (list (tui-physics-effect 'missing)))))))
    (let ((inhibit-message t))
      (tui-physics-app-send app (tui-physics-impulse 'go)))
    (should (eq (tui-physics-app-state app) 'missing))))

(ert-deftest tui-physics-app-recovers-after-a-reducer-error ()
  (tui-physics-app-test--with
      (app (tui-physics-app-test--log-app
            (lambda (_ impulse)
              (if (eq (tui-physics-impulse-type impulse) 'bad)
                  (error "Bad")
                (tui-physics-update 'fine)))))
    (should-error (tui-physics-app-send app (tui-physics-impulse 'bad)))
    (tui-physics-app-send app (tui-physics-impulse 'good))
    (should (eq (tui-physics-app-state app) 'fine))))

(ert-deftest tui-physics-app-wraps-reducers-with-first-plugin-outermost ()
  (cl-flet ((tagger (name)
              (tui-physics-plugin
               :name name
               :wrap-reducer
               (lambda (reducer)
                 (lambda (state impulse)
                   (funcall reducer (cons name state) impulse))))))
    (tui-physics-app-test--with
        (app (tui-physics-app-test--log-app
              (lambda (state _) (tui-physics-update state))
              :plugins (list (tagger 'a) (tagger 'b))))
      (tui-physics-app-send app (tui-physics-impulse 'go))
      (should (equal (tui-physics-app-state app) '(b a))))))

(ert-deftest tui-physics-app-kill-buffer-stops-timers-and-later-impulses ()
  (let* ((before (length timer-list))
         (app (tui-physics-app-test--log-app
               (lambda (state impulse)
                 (tui-physics-update
                  (1+ state) nil
                  (when (eq (tui-physics-impulse-type impulse) 'go)
                    (list (tui-physics-effect
                           'after (list :delay 60 :impulse
                                        (tui-physics-impulse 'late)))))))
               :state 0 :tick-interval 60)))
    (tui-physics-app-start app)
    (tui-physics-app-send app (tui-physics-impulse 'go))
    (should (= (length timer-list) (+ before 2)))
    (kill-buffer (tui-physics-app-buffer app))
    (should (= (length timer-list) before))
    (tui-physics-app-send app (tui-physics-impulse 'go))
    (should (= (tui-physics-app-state app) 1))))

(ert-deftest tui-physics-app-failing-tick-stops-the-app ()
  (tui-physics-app-test--with
      (app (tui-physics-app-test--log-app (lambda (_ _) (error "Bad"))
                                          :tick-interval 60))
    (should-error (tui-physics-app--tick app))
    (should-not (tui-physics-app-live app))))

(ert-deftest tui-physics-app-restart-replaces-the-running-app ()
  (tui-physics-app-test--with (first (tui-physics-example-counter-app))
    (tui-physics-app-test--with (second (tui-physics-example-counter-app))
      (should-not (tui-physics-app-live first))
      (should (tui-physics-app-live second)))))

;;;; Examples

(ert-deftest tui-physics-example-todo-adds-toggles-undoes-and-saves ()
  (let ((tui-physics-example-todo-file (make-temp-file "tui-todo")))
    (unwind-protect
        (progn
          (delete-file tui-physics-example-todo-file)
          (tui-physics-app-test--with (app (tui-physics-example-todo-app))
            (tui-physics-app-test--keys app "q" "SPC" "x" "RET" "TAB" "SPC")
            (should (string-match-p "> \\[x\\] q x"
                                    (tui-physics-app-test--screen app)))
            (should (equal (tui-physics-example-todo--read) '(("q x" . t))))
            (tui-physics-app-test--keys app "<left>")
            (should (string-match-p "> \\[ \\] q x"
                                    (tui-physics-app-test--screen app)))
            (tui-physics-app-test--keys app "DEL" "DEL" "<down>")
            (should-not (plist-get (tui-physics-app-state app) :items))))
      (when (file-exists-p tui-physics-example-todo-file)
        (delete-file tui-physics-example-todo-file)))))

(ert-deftest tui-physics-example-monitor-samples-on-start-and-tick ()
  (cl-letf (((symbol-function 'load-average) (lambda (&optional _) '(0.5))))
    (tui-physics-app-test--with (app (tui-physics-example-monitor-app))
      (tui-physics-app--tick app)
      (should (equal (plist-get (tui-physics-app-state app) :loads) '(0.5 0.5)))
      (should (string-match-p "0\\.50" (tui-physics-app-test--screen app)))
      (should (string-match-p "|##" (tui-physics-app-test--screen app))))))

(ert-deftest tui-physics-example-bounce-stays-in-bounds-and-is-periodic ()
  (tui-physics-app-test--with (app (tui-physics-example-bounce-app))
    (let ((initial (tui-physics-app-test--screen app)))
      ;; Periods are 2 * 39 and 2 * 11 cells; both divide 858.
      (dotimes (_ 858)
        (tui-physics-app--tick app)
        (should (= 1 (cl-count ?O (tui-physics-app-test--screen app)))))
      (should (equal (tui-physics-app-test--screen app) initial)))))

(ert-deftest tui-physics-examples-survive-tiny-viewports ()
  (dolist (maker '(tui-physics-example-counter-app tui-physics-example-todo-app
                   tui-physics-example-monitor-app
                   tui-physics-example-bounce-app))
    (dolist (size '(0 1 2 5))
      (let ((app (funcall maker)))
        (setf (tui-physics-app-width app) size
              (tui-physics-app-height app) size)
        (tui-physics-app-test--with (running app)
          (should (tui-physics-app-live running)))))))

;;; tui-physics-app-test.el ends here
