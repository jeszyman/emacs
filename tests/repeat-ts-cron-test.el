;;; repeat-ts-cron-test.el --- body timestamp moved by :REPEAT_TS_CRON: on DONE  -*- lexical-binding: t; -*-
;; Run: /usr/local/bin/emacs --batch -Q -l ert -l tests/repeat-ts-cron-test.el -f ert-run-tests-batch-and-exit
;; The rule is stored with or without double quotes on real headings (the mod.meeting.series
;; snippet writes the quotes), and both forms must keep the minute.
(require 'package)
(package-initialize)
(require 'org)
(require 'org-repeat-by-cron)

(defconst repeat-ts-cron-test--config
  (expand-file-name "../emacs/public_config.el"
                    (file-name-directory (or load-file-name buffer-file-name))))

;; Evaluate only the js/repeat-ts-cron forms; the rest of the config is not loaded in batch.
(with-temp-buffer
  (insert-file-contents repeat-ts-cron-test--config)
  (condition-case nil
      (while t
        (let ((form (read (current-buffer))))
          (when (and (consp form)
                     (memq (car form) '(defun defvar defconst))
                     (string-prefix-p "js/repeat-ts-cron" (symbol-name (cadr form))))
            (eval form t))))
    (end-of-file nil)))

(defvar org-state)

(defun repeat-ts-cron-test--done (rule-text)
  "Mark an entry DONE whose stored rule is RULE-TEXT; return its body timestamp."
  (with-temp-buffer
    (org-mode)
    (insert "* TODO Meeting\n:PROPERTIES:\n:LOGGING:  nil\n:REPEAT_TS_CRON: " rule-text
            "\n:END:\n<2031-01-01 Wed 08:30-09:30>\n")
    (goto-char (point-min))
    (let ((org-todo-keywords '((sequence "TODO" "|" "DONE")))
          (org-inhibit-logging 'note)
          (org-after-todo-state-change-hook '(js/repeat-ts-cron--prepare))
          (org-trigger-hook '(js/repeat-ts-cron--on-done)))
      (org-set-regexps-and-options)
      (org-todo "DONE")
      (goto-char (point-min))
      (re-search-forward "^<[^>]+>$")
      (match-string-no-properties 0))))

(ert-deftest repeat-ts-cron-quoted-rule-keeps-minute ()
  (should (equal (repeat-ts-cron-test--done "\"30 8 * * 3\"") "<2031-01-08 Wed 08:30-09:30>")))

(ert-deftest repeat-ts-cron-bare-rule-keeps-minute ()
  (should (equal (repeat-ts-cron-test--done "30 8 * * 3") "<2031-01-08 Wed 08:30-09:30>")))

(ert-deftest repeat-ts-cron-quoted-zero-minute-rule ()
  (should (equal (repeat-ts-cron-test--done "\"0 8 * * 3\"") "<2031-01-08 Wed 08:00-09:00>")))

(ert-deftest repeat-ts-cron-next-handles-quoted-rule ()
  (should (equal (js/repeat-ts-cron--next "\"30 8 * * 3\"" "<2031-01-01 Wed 08:30-09:30>")
                 "<2031-01-08 Wed 08:30-09:30>")))

;; js/repeat-ts-cron-cycle marks the series DONE and checks the result.  2026-12-18: a DONE on
;; the Chaudhuri lab meeting series stopped halfway and left a Saturday +1d timestamp.
(defconst repeat-ts-cron-test--series
  (concat "* TODO Lab meeting\n:PROPERTIES:\n:LAST_REPEAT: [2030-12-31 Tue 13:33]\n"
          ":REPEAT_TS_CRON: \"0 9 * * 2,5\"\n:END:\n:LOGBOOK:\n"
          "- State \"DONE\"       from \"TODO\"       [2030-12-31 Tue 13:33]\n:END:\n"
          "- <2031-01-03 Fri 09:00-11:00>\n"))

(defun repeat-ts-cron-test--cycle (trigger-hook)
  "Run `js/repeat-ts-cron-cycle' on the series with TRIGGER-HOOK; return (RESULT . BUFFER-TEXT)."
  (with-temp-buffer
    (org-mode)
    (insert repeat-ts-cron-test--series)
    (goto-char (point-min))
    (let ((org-todo-keywords '((sequence "TODO" "|" "DONE")))
          (org-log-done 'time) (org-log-repeat 'time) (org-log-into-drawer t)
          (org-inhibit-logging 'note)
          (org-after-todo-state-change-hook '(js/repeat-ts-cron--prepare))
          (org-trigger-hook trigger-hook))
      (org-set-regexps-and-options)
      (let ((res (condition-case err (js/repeat-ts-cron-cycle) (error (list 'error err)))))
        (cons res (buffer-string))))))

(ert-deftest repeat-ts-cron-cycle-moves-friday-to-tuesday ()
  (let* ((out (repeat-ts-cron-test--cycle '(js/repeat-ts-cron--on-done)))
         (text (cdr out)))
    (should (stringp (car out)))
    (should (string-match-p "^\\* TODO Lab meeting" text))
    (should (string-match-p "^- <2031-01-07 Tue 09:00-11:00>$" text))
    (should-not (string-match-p "\\+1d" text))
    (should (= 2 (with-temp-buffer (insert text) (count-matches "^- State \"DONE\"" (point-min) (point-max)))))))

(ert-deftest repeat-ts-cron-cycle-signals-on-wrong-date ()
  "Without the cron rewrite the timestamp stays on Saturday +1d, and the cycle signals."
  (let ((out (repeat-ts-cron-test--cycle nil)))
    (should (eq (car-safe (car out)) 'error))))
