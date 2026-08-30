;;; tui-physics-test.el --- Tests for tui-physics -*- lexical-binding: t; -*-

(require 'ert)
(require 'tui-physics)

(ert-deftest tui-physics-node-requires-kind ()
  (should-error (tui-physics-node :props '(:text "x"))))

(ert-deftest tui-physics-node-preserves-declarative-tree ()
  (let* ((leaf (tui-physics-node :kind 'text :key 'leaf :props '(:text "hello")))
         (root (tui-physics-node :kind 'row :key 'root :children (list leaf))))
    (should (eq (tui-physics-node-kind root) 'row))
    (should (eq (tui-physics-node-key leaf) 'leaf))
    (should (equal (tui-physics-node-props leaf) '(:text "hello")))
    (should (equal (tui-physics-node-children root) (list leaf)))))

(ert-deftest tui-physics-walk-is-depth-first ()
  (let* ((left (tui-physics-node :kind 'text :key 'left))
         (right (tui-physics-node :kind 'text :key 'right))
         (root (tui-physics-node :kind 'row :key 'root :children (list left right)))
         visited)
    (tui-physics-walk root
                      (lambda (node)
                        (push (tui-physics-node-key node) visited)))
    (should (equal (nreverse visited) '(root left right)))))

;;; tui-physics-test.el ends here
