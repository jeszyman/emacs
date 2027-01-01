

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

(defun js/org-guide-link-test--shown ()
  "The linked guide text drawn in the current buffer, in buffer order."
  (mapcar (lambda (ov) (substring-no-properties (overlay-get ov 'after-string)))
          (seq-sort-by #'overlay-start #'<
                       (seq-filter (lambda (ov) (overlay-get ov 'js/org-guide-link))
                                   (overlays-in (point-min) (point-max))))))

(ert-deftest js/org-guide-link-shows-the-linked-guide-text ()
  "A guide that opens with an id link shows the guide text kept under the linked heading."
  (require 'org-id)
  (let* ((module (make-temp-file
                  "guide-module-" nil ".org"
                  (concat "* Section guides\n** Introduction\n:PROPERTIES:\n:ID:       js-test-guide-1\n:END:\n\n"
                          "<o{first rule\n- second rule}o>\n\n** Findings\n\n<o{not this one}o>\n")))
         (org-id-locations (make-hash-table :test 'equal))
         (js/org-guide-link--cache (make-hash-table :test 'equal))
         (text (concat "* Report\n** Introduction\n\n<o{[[id:js-test-guide-1][Module: Introduction]]}o>\n\n"
                       "An example, =<o{[[id:js-test-guide-1][label]]}o>=, is not a guide.\n\n"
                       "<o{[[id:js-test-no-such][gone]]}o>\n")))
    (puthash "js-test-guide-1" module org-id-locations)
    (unwind-protect
        (with-temp-buffer
          (insert text)
          (delay-mode-hooks (org-mode))
          (js/org-marks-setup)
          (js/org-guide-links-setup)
          (let ((shown (js/org-guide-link-test--shown)))
            (should (= (length shown) 2))
            (should (equal (car shown) "\nfirst rule\n- second rule"))
            (should (string-match-p "no file holds a heading with the ID js-test-no-such" (cadr shown))))
          ;; The text is drawn, not inserted.
          (should (equal (buffer-string) text))
          ;; A guide link typed later is drawn when font-lock colors its line,
          ;; and text of the report's own after the link starts on a new line.
          (goto-char (point-max))
          (insert "\n<o{[[id:js-test-guide-1]] and name the two runs}o>\n")
          (save-excursion (font-lock-fontify-region (point-min) (point-max)))
          (let ((shown (js/org-guide-link-test--shown)))
            (should (= (length shown) 3))
            (should (equal (nth 2 shown) "\nfirst rule\n- second rule\n")))
          ;; A change to the text under the linked heading is shown after a refresh.
          (with-temp-file module
            (insert "* Section guides\n** Introduction\n:PROPERTIES:\n:ID:       js-test-guide-1\n:END:\n\n"
                    "<o{a rule written later}o>\n"))
          (set-file-times module (time-add (current-time) 5))
          (js/org-guide-links-refresh)
          (should (equal (car (js/org-guide-link-test--shown)) "\na rule written later")))
      (delete-file module))))

(ert-deftest js/org-guide-link-follows-a-change-to-the-linked-file ()
  "A change on disk to the file that holds guide text is drawn in the buffer that shows it.
The function under test runs after a save or a revert of that file's buffer."
  (require 'org-id)
  (let* ((module (make-temp-file
                  "guide-module-" nil ".org"
                  "* Introduction\n:PROPERTIES:\n:ID:       js-test-guide-2\n:END:\n\n<o{before the save}o>\n"))
         (report (make-temp-file "guide-report-" nil ".org"
                                 "* Introduction\n\n<o{[[id:js-test-guide-2][Module: Introduction]]}o>\n"))
         (org-id-locations (make-hash-table :test 'equal))
         (js/org-guide-link--cache (make-hash-table :test 'equal))
         (mbuf (find-file-noselect module))
         (rbuf (find-file-noselect report)))
    (puthash "js-test-guide-2" module org-id-locations)
    (unwind-protect
        (progn
          (with-current-buffer rbuf
            (js/org-guide-links-refresh)
            (should (equal (js/org-guide-link-test--shown) '("\nbefore the save"))))
          (write-region "* Introduction\n:PROPERTIES:\n:ID:       js-test-guide-2\n:END:\n\n<o{after the save}o>\n"
                        nil module nil 'silent)
          (set-file-times module (time-add (current-time) 5))
          ;; Called from a buffer that holds no shown guide text, nothing is redrawn there.
          (with-temp-buffer
            (delay-mode-hooks (org-mode))
            (js/org-guide-links-after-file-change))
          (with-current-buffer rbuf
            (should (equal (js/org-guide-link-test--shown) '("\nbefore the save"))))
          (with-current-buffer mbuf (js/org-guide-links-after-file-change))
          (with-current-buffer rbuf
            (should (equal (js/org-guide-link-test--shown) '("\nafter the save")))))
      (kill-buffer mbuf)
      (kill-buffer rbuf)
      (delete-file module)
      (delete-file report))))

(ert-deftest js/hl-line-screen-line-range-covers-one-screen-line ()
  "In a wrapped paragraph the current-line highlight covers one screen line, not the paragraph."
  (should (eq hl-line-range-function #'js/hl-line-screen-line-range))
  (with-temp-buffer
    (dotimes (_ 400) (insert "word "))
    (insert "\nsecond line\n")
    (goto-char 1000)
    (visual-line-mode 1)
    (let ((range (js/hl-line-screen-line-range)))
      (should (<= (car range) (point)))
      (should (< (point) (cdr range)))
      (should (<= (- (cdr range) (car range)) (1+ (window-width)))))
    ;; Where lines are not wrapped at words, the range is the line of the file.
    (visual-line-mode -1)
    (should (equal (js/hl-line-screen-line-range)
                   (cons (line-beginning-position) (line-beginning-position 2))))))

(ert-deftest js/hl-line-stops-at-the-text-in-text-buffers ()
  "In a text buffer the current-line highlight ends at the end of the text."
  (with-temp-buffer
    (text-mode)
    (should (member '(:extend nil) (cdr (assq 'hl-line face-remapping-alist))))
    ;; A second call adds nothing.
    (let ((before (copy-tree face-remapping-alist)))
      (js/hl-line-stop-at-text)
      (should (equal face-remapping-alist before)))))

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
