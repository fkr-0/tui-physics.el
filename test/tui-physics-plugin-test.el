;;; tui-physics-plugin-test.el --- Tests for plugins and widgets -*- lexical-binding: t; -*-

(require 'ert)
(require 'tui-physics)
(require 'tui-physics-widgets)

(defun tui-physics-plugin-test--node (kind &optional props &rest children)
  "Build an unkeyed KIND node with PROPS and CHILDREN."
  (tui-physics-node :kind kind :props props :children children))

(defun tui-physics-plugin-test--render (width height scene)
  "Render SCENE with the widgets plugin and return rows of WIDTH by HEIGHT."
  (tui-physics-with-registry (tui-physics-registry tui-physics-widgets-plugin)
    (split-string (tui-physics-render-string scene width height) "\n")))

(defun tui-physics-plugin-test--expander (name function)
  "Return a registry whose only kind NAME expands with FUNCTION."
  (tui-physics-registry
   (tui-physics-plugin :name 'test
                       :kinds (list (tui-physics-kind name :expand function)))))

;;;; Registry

(ert-deftest tui-physics-kind-rejects-bad-definitions ()
  (should-error (tui-physics-kind 'row :expand #'identity))
  (should-error (tui-physics-kind 'x))
  (should-error (tui-physics-kind 'x :measure #'ignore))
  (should-error (tui-physics-kind 'x :expand #'identity :paint #'ignore)))

(ert-deftest tui-physics-registry-rejects-conflicts-and-missing-requirements ()
  (let ((a (tui-physics-plugin :name 'a :effects '((save . ignore))))
        (b (tui-physics-plugin :name 'b :effects '((save . ignore))))
        (c (tui-physics-plugin :name 'c :requires '(a))))
    (should-error (tui-physics-registry a a))
    (should-error (tui-physics-registry a b))
    (should-error (tui-physics-registry c))
    (should-error (tui-physics-registry c a))
    (should (tui-physics-registry a c))))

(ert-deftest tui-physics-registry-add-is-persistent-and-replaces-by-name ()
  (let* ((old (tui-physics-plugin :name 'a :version "1"))
         (new (tui-physics-plugin :name 'a :version "2"))
         (dependent (tui-physics-plugin :name 'b :requires '(a)))
         (before (tui-physics-registry old dependent))
         (after (tui-physics-registry-add before new)))
    (should (equal (tui-physics-registry-plugins before) (list old dependent)))
    (should (equal (tui-physics-registry-plugins after) (list new dependent)))))

(ert-deftest tui-physics-plugin-kinds-are-unknown-without-registration ()
  (let ((tui-physics-active-registry nil)
        (scene (tui-physics-plugin-test--node 'progress)))
    (should-error (tui-physics-layout scene 5 1))
    (tui-physics-register-plugin tui-physics-widgets-plugin)
    (should (tui-physics-layout scene 5 1))))

;;;; Expansion

(ert-deftest tui-physics-expansion-keeps-identity-focus-and-layout ()
  (tui-physics-with-registry
      (tui-physics-plugin-test--expander
       'button (lambda (_) (tui-physics-plugin-test--node 'text '(:text "ok"))))
    (let ((scene (tui-physics-plugin-test--node
                  'row nil
                  (tui-physics-node :kind 'button :key 'go
                                    :props '(:focusable t :width 7)))))
      (should (equal (tui-physics-focus-order scene) '(go)))
      (should (= 7 (tui-physics-rect-width
                    (tui-physics-placement-rect
                     (tui-physics-frame-find
                      (tui-physics-layout scene 20 1) 'go))))))))

(ert-deftest tui-physics-endless-expansion-is-an-error ()
  (tui-physics-with-registry
      (tui-physics-plugin-test--expander
       'loop (lambda (_)
               (tui-physics-plugin-test--node
                'row nil (tui-physics-plugin-test--node 'loop))))
    (should (string-match-p
             "expands without end"
             (cadr (should-error
                    (tui-physics-expand
                     (tui-physics-plugin-test--node 'loop))))))))

(ert-deftest tui-physics-duplicate-keys-from-expansions-are-rejected ()
  (tui-physics-with-registry
      (tui-physics-plugin-test--expander
       'x (lambda (_) (tui-physics-node :kind 'text :key 'same)))
    (should-error (tui-physics-validate-scene
                   (tui-physics-plugin-test--node
                    'row nil
                    (tui-physics-plugin-test--node 'x)
                    (tui-physics-plugin-test--node 'x))))))

(ert-deftest tui-physics-plugin-frame-renders-without-its-registry ()
  (let ((frame (tui-physics-with-registry
                   (tui-physics-registry tui-physics-widgets-plugin)
                 (tui-physics-layout
                  (tui-physics-plugin-test--node 'progress '(:value 0.5)) 4 1)))
        (tui-physics-active-registry nil))
    (should (equal (tui-physics-render-frame-string frame) "##--"))))

(ert-deftest tui-physics-broken-plugin-results-are-reported ()
  (dolist (definition
           (list (list :measure (lambda (_ _) '(-1 . 0)) :paint #'ignore)
                 (list :measure (lambda (_ _) '(1 . 1))
                       :paint (lambda (_ _ _) "not a list"))
                 (list :measure (lambda (_ _) '(1 . 1))
                       :layout (lambda (_ _ _) nil))
                 ;; Painting kinds without :layout cannot have children.
                 (list :measure (lambda (_ _) '(1 . 1)) :paint #'ignore)))
    (tui-physics-with-registry
        (tui-physics-registry
         (tui-physics-plugin
          :name 'broken
          :kinds (list (apply #'tui-physics-kind 'broken definition))))
      (should-error
       (tui-physics-layout
        (tui-physics-plugin-test--node
         'row nil
         (tui-physics-plugin-test--node
          'broken nil (tui-physics-plugin-test--node 'text)))
        5 5)))))

;;;; Core changes supporting plugins

(ert-deftest tui-physics-grow-respects-maximum-and-shares-the-rest ()
  (let ((frame (tui-physics-layout
                (tui-physics-plugin-test--node
                 'row nil
                 (tui-physics-node :kind 'spacer :key 'a
                                   :props '(:grow 1 :max-width 3))
                 (tui-physics-node :kind 'spacer :key 'b :props '(:grow 1)))
                20 1)))
    (should (equal (mapcar (lambda (key)
                             (tui-physics-rect-width
                              (tui-physics-placement-rect
                               (tui-physics-frame-find frame key))))
                           '(a b))
                   '(3 17)))))

(ert-deftest tui-physics-text-honors-padding ()
  (should (equal (tui-physics-render-string
                  (tui-physics-plugin-test--node
                   'text '(:text "abcd" :padding 1))
                  5 3)
                 "     \n abc \n     ")))

(ert-deftest tui-physics-faces-appear-only-in-styled-output ()
  (let* ((frame (tui-physics-layout
                 (tui-physics-plugin-test--node
                  'stack '(:face bold)
                  (tui-physics-plugin-test--node
                   'text (list :text (concat "a" (propertize "b" 'face
                                                             'italic)))))
                 3 1))
         (styled (tui-physics-render-frame-string frame t)))
    (should (equal-including-properties
             (tui-physics-render-frame-string frame) "ab "))
    (should (equal (mapcar (lambda (index)
                             (get-text-property index 'face styled))
                           '(0 1 2))
                   '(bold italic bold)))))

;;;; Widgets

(ert-deftest tui-physics-widgets-panel-frames-its-children ()
  (should (equal (tui-physics-plugin-test--render
                  10 4 (tui-physics-plugin-test--node
                        'panel '(:title "Hi")
                        (tui-physics-plugin-test--node 'text '(:text "one"))
                        (tui-physics-plugin-test--node 'text '(:text "two"))))
                 '("+ Hi ----+"
                   "|one     |"
                   "|two     |"
                   "+--------+"))))

(ert-deftest tui-physics-widgets-list-scrolls-to-selection ()
  (let ((props '(:items ("a" "b" "c" "d") :selected 2)))
    (should (equal (tui-physics-plugin-test--render
                    3 2 (tui-physics-plugin-test--node 'list props))
                   '("  b" "> c"))))
  (should (equal (tui-physics-plugin-test--render
                  3 2 (tui-physics-plugin-test--node 'list))
                 '("   " "   "))))

(ert-deftest tui-physics-widgets-progress-validates-value ()
  (should-error (tui-physics-plugin-test--render
                 5 1 (tui-physics-plugin-test--node 'progress '(:value 2)))))

(ert-deftest tui-physics-widgets-grid-places-rows-and-columns ()
  (should (equal (tui-physics-plugin-test--render
                  7 3 (apply #'tui-physics-plugin-test--node
                             'grid '(:columns 2 :gap 1)
                             (mapcar (lambda (text)
                                       (tui-physics-plugin-test--node
                                        'text (list :text text)))
                                     '("a" "b" "c"))))
                 '("a   b  " "       " "c      "))))

;;; tui-physics-plugin-test.el ends here
