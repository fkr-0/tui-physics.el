;;; tui-physics-test.el --- Tests for tui-physics -*- lexical-binding: t; -*-

(require 'ert)
(require 'tui-physics)

(defun tui-physics-test--text (key text &rest props)
  "Build a focusable-friendly text node with KEY, TEXT and PROPS."
  (tui-physics-node :kind 'text :key key :props (append (list :text text) props)))

(ert-deftest tui-physics-node-requires-kind ()
  (should-error (tui-physics-node :props '(:text "x"))))

(ert-deftest tui-physics-node-preserves-declarative-tree ()
  (let* ((leaf (tui-physics-test--text 'leaf "hello"))
         (root (tui-physics-node :kind 'row :key 'root :children (list leaf))))
    (should (eq (tui-physics-node-kind root) 'row))
    (should (eq (tui-physics-node-key leaf) 'leaf))
    (should (equal (tui-physics-node-props leaf) '(:text "hello")))
    (should (equal (tui-physics-node-children root) (list leaf)))))

(ert-deftest tui-physics-walk-is-depth-first ()
  (let* ((left (tui-physics-test--text 'left "L"))
         (right (tui-physics-test--text 'right "R"))
         (root (tui-physics-node :kind 'row :key 'root :children (list left right)))
         visited)
    (tui-physics-walk root
                      (lambda (node)
                        (push (tui-physics-node-key node) visited)))
    (should (equal (nreverse visited) '(root left right)))))

(ert-deftest tui-physics-scene-rejects-duplicate-stable-identity ()
  (let ((scene (tui-physics-node
                :kind 'row :key 'root
                :children (list (tui-physics-test--text 'same "a")
                                (tui-physics-test--text 'same "b")))))
    (should-error (tui-physics-validate-scene scene))))

(ert-deftest tui-physics-focusable-node-requires-key ()
  (should-error
   (tui-physics-validate-scene
    (tui-physics-node :kind 'text :props '(:text "x" :focusable t)))))

(ert-deftest tui-physics-scene-rejects-contradictory-constraints ()
  (should-error
   (tui-physics-validate-scene
    (tui-physics-node :kind 'text :key 'bad
                      :props '(:text "x" :min-width 4 :max-width 2)))))

(ert-deftest tui-physics-measure-obeys-intrinsic-gap-padding-and-constraints ()
  (let ((scene
         (tui-physics-node
          :kind 'row :key 'root :props '(:gap 1 :padding 1 :min-height 5)
          :children (list (tui-physics-test--text 'left "abc")
                          (tui-physics-test--text 'right "xy")))))
    (should (equal (tui-physics-measure scene) '(8 . 5)))))

(ert-deftest tui-physics-row-grow-distributes-bounded-space-deterministically ()
  (let* ((scene
          (tui-physics-node
           :kind 'row :key 'root :props '(:gap 1)
           :children
           (list (tui-physics-test--text 'fixed "A" :width 2)
                 (tui-physics-test--text 'grow-a "B" :grow 1)
                 (tui-physics-test--text 'grow-b "C" :grow 2))))
         (frame (tui-physics-layout scene 12 1)))
    (should (= (tui-physics-rect-width
                (tui-physics-placement-rect
                 (tui-physics-frame-find frame 'fixed)))
               2))
    ;; Intrinsic one-cell bases are conserved; six free cells then split 1:2.
    (should (= (tui-physics-rect-width
                (tui-physics-placement-rect
                 (tui-physics-frame-find frame 'grow-a)))
               3))
    (should (= (tui-physics-rect-width
                (tui-physics-placement-rect
                 (tui-physics-frame-find frame 'grow-b)))
               5))))

(ert-deftest tui-physics-layout-preserves-overflow-but-clips-to-parent ()
  (let* ((scene
          (tui-physics-node
           :kind 'row :key 'root
           :children (list (tui-physics-test--text 'wide "abcdef" :width 6))))
         (frame (tui-physics-layout scene 3 1))
         (wide (tui-physics-frame-find frame 'wide)))
    (should (= (tui-physics-rect-width (tui-physics-placement-rect wide)) 6))
    (should (= (tui-physics-rect-width (tui-physics-placement-clip wide)) 3))
    (should (equal (tui-physics-render-frame-string frame) "abc"))))

(ert-deftest tui-physics-stack-has-explicit-last-child-occlusion ()
  (let ((scene
         (tui-physics-node
          :kind 'stack :key 'root
          :children
          (list (tui-physics-node :kind 'spacer :key 'back
                                  :props '(:fill-char ?.))
                (tui-physics-test--text 'front "X")))))
    (should (equal (tui-physics-render-string scene 3 1) "X.."))))

(ert-deftest tui-physics-focus-navigation-is-scene-derived-and-wraps ()
  (let ((scene
         (tui-physics-node
          :kind 'column :key 'root
          :children
          (list (tui-physics-test--text 'a "A" :focusable t)
                (tui-physics-test--text 'skip "S" :focusable t :disabled t)
                (tui-physics-test--text 'b "B" :focusable t)))))
    (should (equal (tui-physics-focus-order scene) '(a b)))
    (should (eq (tui-physics-focus-next scene nil) 'a))
    (should (eq (tui-physics-focus-next scene 'a) 'b))
    (should (eq (tui-physics-focus-next scene 'b) 'a))
    (should (eq (tui-physics-focus-next scene 'a 'backward) 'b))))

(ert-deftest tui-physics-dispatch-keeps-effects-outside-pure-state-transition ()
  (let* ((state '(:count 1))
         (impulse (tui-physics-key-impulse ?+ 10))
         (reducer
          (lambda (old event)
            (should (equal old state))
            (should (= (tui-physics-impulse-payload event) ?+))
            (tui-physics-update
             '(:count 2)
             '((increment . 1))
             (list (tui-physics-effect 'announce '(:count 2))))))
         (update (tui-physics-dispatch state impulse reducer)))
    (should (equal (tui-physics-update-state update) '(:count 2)))
    (should (equal (tui-physics-update-actions update) '((increment . 1))))
    (should (eq (tui-physics-effect-type (car (tui-physics-update-effects update)))
                'announce))))

(ert-deftest tui-physics-tick-is-explicit-and-reproducible ()
  (let ((tick (tui-physics-tick-impulse 42 0.25)))
    (should (eq (tui-physics-impulse-type tick) 'tick))
    (should (= (tui-physics-impulse-at tick) 42))
    (should (= (plist-get (tui-physics-impulse-payload tick) :delta) 0.25))))

(ert-deftest tui-physics-buffer-backend-is-only-a-projection ()
  (let ((buffer (generate-new-buffer " *tui-physics-test*"))
        (scene (tui-physics-test--text 'label "hello")))
    (unwind-protect
        (progn
          (tui-physics-render-buffer scene 5 1 buffer)
          (with-current-buffer buffer
            (should (equal (buffer-string) "hello"))
            (should (tui-physics-frame-p tui-physics-buffer-frame))))
      (kill-buffer buffer))))

;;; tui-physics-test.el ends here
