;; Regression test: C-c C-o and C-u C-c C-o on a file link to an .html file
;; both hand the file to Brave, never to an Emacs buffer or frame.
;; Run against the live daemon, which has the config loaded:
;;   emacsclient --socket-name ~/.emacs.d/server/server --eval \
;;     '(let (r) (with-temp-buffer (insert-file-contents "~/repos/emacs/tests/test_open_html_in_brave.el") (condition-case nil (while t (push (eval (read (current-buffer)) t) r)) (end-of-file))) (nreverse r))'
;; Process launches, frame creation and file visits are stubbed and recorded;
;; nothing opens.
(let* ((dir (make-temp-file "open-html-test" t))
       (html (expand-file-name "METHOD.html" dir))
       (src (expand-file-name "src.org" dir))
       (run
        (lambda (name arg)
          (let (calls)
            (with-current-buffer (find-file-noselect src)
              (goto-char (point-min))
              (search-forward "METHOD")
              (cl-letf (((symbol-function 'start-process)
                         (lambda (&rest a) (push (cons 'process (cddr a)) calls) nil))
                        ((symbol-function 'start-process-shell-command)
                         (lambda (&rest a) (push (list 'shell (nth 2 a)) calls) nil))
                        ((symbol-function 'call-process)
                         (lambda (&rest a) (push (cons 'call a) calls) 0))
                        ((symbol-function 'make-frame)
                         (lambda (&rest _) (push '(make-frame) calls) (selected-frame)))
                        ((symbol-function 'find-file)
                         (lambda (f &rest _) (push (list 'visit f) calls)))
                        ((symbol-function 'find-file-other-window)
                         (lambda (f &rest _) (push (list 'visit f) calls))))
                (save-window-excursion (my-org-open-at-point arg))))
            (let* ((text (format "%S" calls))
                   (brave (string-match-p "brave" text))
                   (emacs (string-match-p "visit\\|make-frame" text)))
              (list (if (and brave (not emacs)) 'PASS 'FAIL) name :calls (reverse calls)))))))
  (with-temp-file html (insert "<html><body>x</body></html>"))
  (with-temp-file src (insert "reading copy: [[file:METHOD.html][METHOD.html]]\n"))
  (unwind-protect
      (list (funcall run "C-c C-o" nil)
            (funcall run "C-u C-c C-o" '(4)))
    (when (get-file-buffer src) (kill-buffer (get-file-buffer src)))
    (delete-directory dir t)))
