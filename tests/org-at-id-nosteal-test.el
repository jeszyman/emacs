;;; org-at-id-nosteal-test.el --- js/org-at-id-nosteal writes state-change notes at once  -*- lexical-binding: t; -*-
;; Run: /usr/local/bin/emacs -Q --batch -l tests/org-at-id-nosteal-test.el -f ert-run-tests-batch-and-exit
(require 'ert)
(require 'org)
(require 'org-id)

(defconst nosteal-test--config
  (expand-file-name "../emacs/public_config.el" (file-name-directory (or load-file-name buffer-file-name))))

;; Load only the helper's defun from the tangled config.
(with-temp-buffer
  (insert-file-contents nosteal-test--config)
  (goto-char (point-min))
  (search-forward "(defun js/org-at-id-nosteal")
  (goto-char (match-beginning 0))
  (eval (read (current-buffer)) t))

(ert-deftest nosteal-writes-state-change-note ()
  "A logged state change made through the helper lands in the LOGBOOK before it returns."
  (let* ((file (make-temp-file "nosteal" nil ".org"))
         (id "aaaa1111-2222-3333-4444-nosteal0test")
         (org-todo-keywords '((sequence "TODO(t)" "INPROCESS(p!)" "|" "DONE(d)")))
         (org-log-into-drawer t)
         ;; Mirror an interactive session, where some mode makes the hook buffer-local.
         (org-mode-hook (list (lambda () (add-hook 'post-command-hook #'ignore nil t)))))
    (unwind-protect
        (progn
          (with-temp-file file
            (insert "* TODO Test heading\n:PROPERTIES:\n:ID:       " id "\n:END:\n"))
          (with-current-buffer (find-file-noselect file)
            (org-mode)
            (org-id-add-location id file))
          (js/org-at-id-nosteal id (lambda () (org-todo "INPROCESS")))
          (should (string-match-p "State \"INPROCESS\"  from \"TODO\""
                                  (with-temp-buffer (insert-file-contents file) (buffer-string)))))
      (remove-hook 'post-command-hook #'org-add-log-note)
      (let ((b (find-buffer-visiting file))) (when b (with-current-buffer b (set-buffer-modified-p nil)) (kill-buffer b)))
      (delete-file file))))

(ert-deftest nosteal-ignores-active-region ()
  "FN runs with no active region, and the buffer's own region is left as it was.
2026-10-13: with a region left active in mpnst.org from the top of the file,
org-schedule through the helper looped over the region and failed with
\"Before first headline\"; org-todo and org-set-tags loop over a region the same way."
  (let* ((file (make-temp-file "nosteal" nil ".org"))
         (id "bbbb1111-2222-3333-4444-nosteal0regn")
         seen)
    (unwind-protect
        (progn
          (with-temp-file file
            (insert "#+title: t\n\n* TODO First\n* TODO Second\n:PROPERTIES:\n:ID:       " id "\n:END:\n"))
          (transient-mark-mode 1)
          (with-current-buffer (find-file-noselect file)
            (org-mode)
            (org-id-add-location id file)
            (goto-char (point-min))
            (push-mark (point-max) t t))
          (js/org-at-id-nosteal id (lambda () (setq seen (org-region-active-p))))
          (should-not seen)
          (should (buffer-local-value 'mark-active (find-buffer-visiting file))))
      (let ((b (find-buffer-visiting file))) (when b (with-current-buffer b (set-buffer-modified-p nil)) (kill-buffer b)))
      (delete-file file))))

(ert-deftest nosteal-lands-on-entry-with-id-when-lookup-is-stale ()
  "FN runs at the entry that holds ID even when `org-id-find' returns a stale position.
2026-11-18: org-roam's advice on `org-id-find' returned the position stored in
its database, two lines above the Career weekly review heading after an edit
above it shifted the text, and the helper ran at the heading before it."
  (let* ((file (make-temp-file "nosteal" nil ".org"))
         (id "cccc1111-2222-3333-4444-nosteal0stal")
         seen)
    (unwind-protect
        (progn
          (with-temp-file file
            (insert "* TODO Other heading\n:PROPERTIES:\n:ID:       other-id\n:END:\nbody\n"
                    "* TODO Target heading\n:PROPERTIES:\n:ID:       " id "\n:END:\n"))
          (with-current-buffer (find-file-noselect file) (org-mode))
          (cl-letf (((symbol-function 'org-id-find)
                     (lambda (_id &optional _markerp)
                       (with-current-buffer (find-buffer-visiting file)
                         (copy-marker (point-min))))))
            (js/org-at-id-nosteal id (lambda () (setq seen (org-entry-get nil "ID")))))
          (should (equal seen id)))
      (let ((b (find-buffer-visiting file))) (when b (with-current-buffer b (set-buffer-modified-p nil)) (kill-buffer b)))
      (delete-file file))))

(ert-deftest nosteal-error-leaves-buffer-unchanged ()
  "When FN signals after editing, the helper undoes FN's edits and the buffer stays unmodified.
2026-12-18: org-todo DONE on the Chaudhuri lab meeting series stopped with
inhibited-interaction after writing LAST_REPEAT and a +1d Saturday timestamp,
and those half-made edits stayed in the unsaved career.org buffer."
  (let* ((file (make-temp-file "nosteal" nil ".org"))
         (id "dddd1111-2222-3333-4444-nosteal0errr")
         (text (concat "* TODO Series\n:PROPERTIES:\n:ID:       " id "\n:END:\n- <2026-12-18 Fri 09:00>\n"))
         res)
    (unwind-protect
        (progn
          (with-temp-file file (insert text))
          (with-current-buffer (find-file-noselect file)
            (org-mode)
            (org-id-add-location id file))
          (setq res (js/org-at-id-nosteal
                     id (lambda ()
                          (org-entry-put nil "LAST_REPEAT" "[2026-12-18 Fri 12:25]")
                          (signal 'inhibited-interaction nil))))
          (should (string-prefix-p "ERROR:" res))
          (with-current-buffer (find-buffer-visiting file)
            (should (equal (buffer-string) text))
            (should-not (buffer-modified-p))))
      (let ((b (find-buffer-visiting file))) (when b (with-current-buffer b (set-buffer-modified-p nil)) (kill-buffer b)))
      (delete-file file))))
