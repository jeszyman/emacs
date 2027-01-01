

;; Regression test, run in the live daemon: a failing ~org-glossary-mode~ must not stop ~org-mode-hook~ before ~global-font-lock-mode-enable-in-buffer~ runs, or org buffers lose syntax highlighting on every open and auto-revert.

;; #+name: org-glossary-hook-test

;;; org-glossary-hook-test.el --- live-daemon ERT test  -*- lexical-binding: t; -*-
;; Run: emacsclient --socket-name ~/.emacs.d/server/server --eval
;;   '(progn (load-file "~/repos/emacs/tests/org-glossary-hook-test.el")
;;           (ert-stats-completed-unexpected (ert-run-tests-batch "^js/org-")))'
;; A result of 0 means pass.
(require 'ert)
(require 'cl-lib)

(ert-deftest js/org-glossary-error-keeps-font-lock ()
  "An error from `org-glossary-mode' leaves font-lock on in a visited org file."
  (should (memq #'js/org-glossary-mode-maybe (default-value 'org-mode-hook)))
  (let ((file (make-temp-file "glossary-hook-" nil ".org" "* Heading\n")))
    (unwind-protect
        (cl-letf (((symbol-function 'org-glossary-mode)
                   (lambda (&rest _) (signal 'args-out-of-range '(90 103)))))
          (let ((buf (find-file-noselect file)))
            (unwind-protect
                (with-current-buffer buf
                  (should (derived-mode-p 'org-mode))
                  (should font-lock-mode))
              (kill-buffer buf))))
      (delete-file file))))

(ert-deftest js/org-glossary-scan-skips-empty-nested ()
  "The work.org scanner emits no source for a glossary heading holding an empty
nested glossary-type heading, which would crash collection under
`org-glossary-toplevel-only' nil; a sibling heading with terms is still emitted."
  (let ((file (make-temp-file
               "glossary-scan-" nil ".org"
               (concat "* Acronyms\n- CTF :: Children's Tumor Foundation\n"
                       "** Glossary\n"
                       "* Glossary\n- cfDNA :: cell-free DNA\n"))))
    (unwind-protect
        (should (equal (js/org-glossary-scan-file file)
                       (list (format "%s::*Glossary" file))))
      (delete-file file))))

(ert-deftest js/org-glossary-quit-keeps-font-lock ()
  "A quit during `org-glossary-mode' leaves font-lock on in a visited org file."
  (let ((file (make-temp-file "glossary-quit-" nil ".org" "* Heading\n")))
    (unwind-protect
        (cl-letf (((symbol-function 'org-glossary-mode)
                   (lambda (&rest _) (signal 'quit nil))))
          (let ((buf (condition-case nil (find-file-noselect file)
                       (quit (get-file-buffer file)))))
            (unwind-protect
                (with-current-buffer buf
                  (should font-lock-mode))
              (kill-buffer buf))))
      (delete-file file))))

(ert-deftest js/org-glossary-missing-matcher-keeps-font-lock ()
  "With the glossary keyword installed and no term matcher, fontification raises
no error, a keyword after the glossary's is still applied, and one rebuild of
the matcher is scheduled however often the buffer is fontified."
  (require 'org-glossary)
  (let ((scheduled 0)
        (timer (symbol-function 'run-with-idle-timer)))
    (cl-letf (((symbol-function 'run-with-idle-timer)
               (lambda (secs repeat fn &rest args)
                 (if (eq fn #'js/org-glossary--rebuild-matcher)
                     (setq scheduled (1+ scheduled))
                   (apply timer secs repeat fn args)))))
      (with-temp-buffer
        (insert "* Heading\nAlpha <o{ a guide }o> omega\n")
        (org-mode)
        (font-lock-add-keywords nil org-glossary--font-lock-keywords)
        (should-not org-glossary--term-matcher)
        (font-lock-flush)
        (font-lock-ensure)
        (font-lock-flush)
        (font-lock-ensure)
        (goto-char (point-min))
        (search-forward "a guide")
        (should (memq 'js/org-mark-guide-face
                      (ensure-list (get-text-property (1- (point)) 'face))))
        (should (= scheduled 1))))))

(ert-deftest js/org-glossary-rebuild-takes-base-matcher ()
  "An indirect buffer with no term matcher takes the matcher of its base buffer."
  (require 'org-glossary)
  (with-temp-buffer
    (insert "* Heading\ntext\n")
    (delay-mode-hooks (org-mode))
    (setq-local org-glossary-mode t)
    (setq org-glossary--term-matcher (make-vector 256 nil))
    (let ((view (make-indirect-buffer (current-buffer)
                                      (generate-new-buffer-name " glossary-view") t)))
      (unwind-protect
          (with-current-buffer view
            (setq org-glossary--term-matcher nil)
            (js/org-glossary--rebuild-matcher view)
            (should (vectorp org-glossary--term-matcher)))
        (kill-buffer view)))))

(ert-deftest js/org-ref-glossary-link-has-no-lookup ()
  "Coloring a line with a glossary link does not run org-ref's lookup of the entry."
  (require 'org-ref-glossary)
  (should-not org-ref-activate-glossary-links)
  (should-not (seq-filter (lambda (entry)
                            (eq (plist-get (cdr entry) :activate-func) 'or-activate-glossary))
                          org-link-parameters))
  (let ((calls 0))
    (cl-letf (((symbol-function 'or-parse-glossary-entry)
               (lambda (&rest _) (setq calls (1+ calls)) nil))
              ((symbol-function 'or-parse-acronym-entry)
               (lambda (&rest _) (setq calls (1+ calls)) nil)))
      (with-temp-buffer
        (insert "* Heading\n\nText with [[gls:term]], [[Gls:term]], and [[glspl:term]].\n")
        (delay-mode-hooks (org-mode))
        (font-lock-fontify-region (point-min) (point-max))
        (should (= calls 0))))))

(defun js/org-marks-test--faces (text)
  "Faces at the first occurrence of TEXT in the current buffer, as a list."
  (save-excursion
    (goto-char (point-min))
    (search-forward text)
    (let ((face (get-text-property (match-beginning 0) 'face)))
      (if (listp face) face (list face)))))

(defconst js/org-marks-test--text
  (concat "* Heading\n\n<o{ first line\nsecond line\n}o>\n\n"
          "<o{ no closing delimiter\n\nafter the blank line }o>\n\n"
          "<o{ before a heading\n** Sub\nunder the heading }o>\n\n"
          "Alpha <y{ one line }y> omega\n")
  "A guide over three lines, two unclosed guide marks, and a one-line mark.")

(ert-deftest js/org-marks-guide-spans-lines ()
  "A guide is colored over several lines; a blank line or a heading leaves it unclosed."
  (with-temp-buffer
    (insert js/org-marks-test--text)
    (delay-mode-hooks (org-mode))
    (js/org-marks-setup)
    (font-lock-fontify-region (point-min) (point-max))
    (should (memq 'js/org-mark-guide-face (js/org-marks-test--faces "first line")))
    (should (memq 'js/org-mark-guide-face (js/org-marks-test--faces "second line")))
    (dolist (text '("no closing delimiter" "after the blank line" "before a heading" "under the heading"))
      (should-not (memq 'js/org-mark-guide-face (js/org-marks-test--faces text))))
    (should (memq 'js/org-mark-hl-yellow-face (js/org-marks-test--faces "one line")))
    ;; With the cursor on the second line, the whole guide is the mark at point.
    (goto-char (point-min))
    (search-forward "second line")
    (let* ((mark (js/org-marks--mark-at-point))
           (text (and mark (buffer-substring-no-properties (car mark) (cdr mark)))))
      (should (equal text "<o{ first line\nsecond line\n}o>")))
    ;; The closing delimiter typed on a later line colors the earlier lines,
    ;; when font-lock is asked to color the changed line only.
    ;; `font-lock-fontify-region' moves point, so each call is in `save-excursion'.
    (goto-char (point-max))
    (insert "\n<o{ typed first\nthen a second line")
    (save-excursion (font-lock-fontify-region (line-beginning-position) (line-end-position)))
    (should-not (memq 'js/org-mark-guide-face (js/org-marks-test--faces "typed first")))
    (insert " }o>")
    (save-excursion (font-lock-fontify-region (line-beginning-position) (line-end-position)))
    (should (memq 'js/org-mark-guide-face (js/org-marks-test--faces "typed first")))
    (should (memq 'js/org-mark-guide-face (js/org-marks-test--faces "then a second line")))
    ;; The opening delimiter deleted from the first line uncolors the later line.
    (goto-char (point-min))
    (search-forward "<o{ typed first")
    (delete-region (match-beginning 0) (+ (match-beginning 0) 3))
    (save-excursion (font-lock-fontify-region (line-beginning-position) (line-end-position)))
    (should-not (memq 'js/org-mark-guide-face (js/org-marks-test--faces "then a second line")))))

(ert-deftest js/org-marks-export-drops-a-guide-over-lines ()
  "The export step deletes a guide over several lines and leaves an unclosed mark."
  (with-temp-buffer
    (insert js/org-marks-test--text)
    (delay-mode-hooks (org-mode))
    (js/org-marks-preprocess 'html)
    (let ((text (buffer-string)))
      (should-not (string-match-p "first line\\|second line" text))
      (should (string-match-p "no closing delimiter" text))
      (should (string-match-p "before a heading" text))
      (should (string-match-p "background-color:#fff176\">one line" text)))))

(ert-deftest js/org-table-widget-quit-keeps-font-lock ()
  "A quit during `org-table-widget-mode' leaves font-lock on in a visited org file."
  (let ((file (make-temp-file "table-widget-quit-" nil ".org"
                              "* Heading\n| a | b |\n|---+---|\n| 1 | 2 |\n")))
    (unwind-protect
        (cl-letf (((symbol-function 'org-table-widget-mode)
                   (lambda (&rest _) (signal 'quit nil))))
          (let ((buf (condition-case nil (find-file-noselect file)
                       (quit (get-file-buffer file)))))
            (unwind-protect
                (with-current-buffer buf
                  (should font-lock-mode))
              (kill-buffer buf))))
      (delete-file file))))

(ert-deftest js/org-table-widget-skips-large-buffers ()
  "The table widget is not scheduled for an org buffer over the size limit."
  (let ((js/org-table-widget-max-buffer-size 10)
        (scheduled nil))
    (cl-letf (((symbol-function 'run-with-idle-timer)
               (lambda (&rest _) (setq scheduled t))))
      (with-temp-buffer
        (setq buffer-file-name "/tmp/large.org")
        (insert "* A heading longer than ten characters\n")
        (js/org-table-widget-mode-maybe)
        (setq buffer-file-name nil)))
    (should-not scheduled)))
