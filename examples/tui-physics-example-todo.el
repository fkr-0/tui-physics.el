;;; tui-physics-example-todo.el --- Forms, focus and persistence -*- lexical-binding: t; -*-

;;; Commentary:

;; A todo list with a text input.  It shows scene-derived focus, the bundled
;; widgets, a custom effect that writes a file, and the undo plugin.
;;
;; TAB moves between the input and the list.  In the input, type and press RET
;; to add an item.  In the list, SPC toggles and DEL removes the selected item.
;; <left> undoes the last change and C-c C-q quits.
;;
;; Items are saved to `tui-physics-example-todo-file' when that is non-nil.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'tui-physics)
(require 'tui-physics-app)
(require 'tui-physics-widgets)
(require 'tui-physics-example-undo)

(defvar tui-physics-example-todo-file nil
  "File in which to save todo items, or nil to keep them in memory.")

(defun tui-physics-example-todo--put (state &rest changes)
  "Return a copy of plist STATE with the plist CHANGES applied."
  (let ((copy (copy-sequence state)))
    (while changes
      (setq copy (plist-put copy (pop changes) (pop changes))))
    copy))

(defun tui-physics-example-todo-view (state)
  "Return the scene for STATE."
  (let* ((focus (plist-get state :focus))
         (items (plist-get state :items))
         (done (cl-count-if #'cdr items))
         (total (length items)))
    (tui-physics-node
     :kind 'column :key 'root
     :children
     (list
      (tui-physics-node
       :kind 'panel :key 'input
       :props (list :title "New item" :focusable t
                    :face (and (eq focus 'input) 'bold))
       :children
       (list (tui-physics-node
              :kind 'text
              :props (list :text (concat (plist-get state :draft)
                                         (and (eq focus 'input) "_"))))))
      (tui-physics-node
       :kind 'panel :key 'items
       :props (list :title "Items" :focusable t :grow 1
                    :face (and (eq focus 'items) 'bold))
       :children
       (list (tui-physics-node
              :kind 'list
              :props (list :items (mapcar
                                   (lambda (item)
                                     (concat (if (cdr item) "[x] " "[ ] ")
                                             (car item)))
                                   items)
                           :selected (and (eq focus 'items)
                                          (plist-get state :selected))
                           :grow 1))))
      (tui-physics-node
       :kind 'row :key 'status :props '(:gap 1)
       :children
       (list (tui-physics-node
              :kind 'text :props (list :text (format "%d/%d" done total)))
             (tui-physics-node
              :kind 'progress
              :props (list :value (if (> total 0) (/ (float done) total) 0)
                           :grow 1))))))))

(defun tui-physics-example-todo--save (state)
  "Return an update to STATE that also saves its items."
  (tui-physics-update
   state nil (list (tui-physics-effect 'todo-save (plist-get state :items)))))

(defun tui-physics-example-todo--input-key (state key)
  "Return the update of STATE after KEY in the input field."
  (let ((draft (plist-get state :draft)))
    (cond
     ((and (equal key "RET") (not (string-blank-p draft)))
      (tui-physics-example-todo--save
       (tui-physics-example-todo--put
        state :draft ""
        :items (append (plist-get state :items) (list (cons draft nil))))))
     ((and (equal key "DEL") (> (length draft) 0))
      (tui-physics-update
       (tui-physics-example-todo--put state :draft (substring draft 0 -1))))
     ((equal key "SPC")
      (tui-physics-update
       (tui-physics-example-todo--put state :draft (concat draft " "))))
     ;; The text backend draws only glyphs that are one cell wide.
     ((and (= (length key) 1) (= (string-width key) 1))
      (tui-physics-update
       (tui-physics-example-todo--put state :draft (concat draft key))))
     (t (tui-physics-update state)))))

(defun tui-physics-example-todo--list-key (state key)
  "Return the update of STATE after KEY in the item list."
  (let* ((items (plist-get state :items))
         (selected (plist-get state :selected))
         (final (1- (length items))))
    (cond
     ((null items) (tui-physics-update state))
     ((member key '("<up>" "<down>"))
      (tui-physics-update
       (tui-physics-example-todo--put
        state :selected (max 0 (min final (+ selected
                                             (if (equal key "<up>") -1 1)))))))
     ((equal key "SPC")
      (tui-physics-example-todo--save
       (tui-physics-example-todo--put
        state :items (cl-loop for item in items
                              for index from 0
                              collect (if (= index selected)
                                          (cons (car item) (not (cdr item)))
                                        item)))))
     ((equal key "DEL")
      (tui-physics-example-todo--save
       (tui-physics-example-todo--put
        state
        :items (append (seq-take items selected) (nthcdr (1+ selected) items))
        :selected (max 0 (min selected (1- final))))))
     (t (tui-physics-update state)))))

(defun tui-physics-example-todo-reducer (state impulse)
  "Return the update of STATE after IMPULSE."
  (let ((key (tui-physics-impulse-payload impulse))
        (focus (plist-get state :focus)))
    (cond
     ((not (eq (tui-physics-impulse-type impulse) 'key))
      (tui-physics-update state))
     ((member key '("TAB" "<backtab>"))
      (tui-physics-update
       (tui-physics-example-todo--put
        state :focus (tui-physics-focus-next
                      (tui-physics-example-todo-view state) focus
                      (if (equal key "TAB") 'forward 'backward)))))
     ((eq focus 'input) (tui-physics-example-todo--input-key state key))
     (t (tui-physics-example-todo--list-key state key)))))

(defun tui-physics-example-todo--write (_app items)
  "Save ITEMS to `tui-physics-example-todo-file', if that is set."
  (when tui-physics-example-todo-file
    (with-temp-file tui-physics-example-todo-file
      (prin1 items (current-buffer)))))

(defun tui-physics-example-todo--read ()
  "Return the items saved in `tui-physics-example-todo-file'."
  (when (and tui-physics-example-todo-file
             (file-exists-p tui-physics-example-todo-file))
    (with-temp-buffer
      (insert-file-contents tui-physics-example-todo-file)
      (read (current-buffer)))))

(defconst tui-physics-example-todo-plugin
  (tui-physics-plugin
   :name 'todo-storage
   :requires '(widgets)
   :effects '((todo-save . tui-physics-example-todo--write)))
  "Plugin that performs the `todo-save' effect.")

(defun tui-physics-example-todo-app ()
  "Return a new todo app."
  (tui-physics-app
   :name "TUI Todo"
   :state (list :focus 'input :draft "" :selected 0
                :items (tui-physics-example-todo--read))
   :view #'tui-physics-example-todo-view
   :reducer #'tui-physics-example-todo-reducer
   :plugins (list tui-physics-widgets-plugin
                  tui-physics-example-todo-plugin
                  (tui-physics-example-undo-plugin "<left>"))
   ;; The input needs every letter, so only C-c C-q quits.
   :quit-keys nil))

;;;###autoload
(defun tui-physics-example-todo ()
  "Run the todo example."
  (interactive)
  (tui-physics-app-run (tui-physics-example-todo-app)))

(provide 'tui-physics-example-todo)

;;; tui-physics-example-todo.el ends here
