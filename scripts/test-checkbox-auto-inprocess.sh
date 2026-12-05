#!/usr/bin/env bash
# Live check for Base Emacs > Org-mode > Checkboxes: checking a box with C-c C-c
# under a TODO heading whose checkbox cookie is then partly complete sets the
# heading to INPROCESS; checking the last box sets it to DONE, and a repeating
# heading with RESET_CHECK_BOXES comes back as TODO with its boxes cleared.
# Runs against the running daemon in temporary buffers, and also checks the
# tangled public_config.el.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
E=(emacsclient --socket-name "$HOME/.emacs.d/server/server")
fail=0
if grep -q "^(defun js/org-checkbox-auto-state" "$here/emacs/public_config.el"; then
  echo "PASS: public_config.el defines js/org-checkbox-auto-state"
else
  echo "FAIL: public_config.el does not define js/org-checkbox-auto-state"; fail=1
fi
# The live keyword sequence, without the logging markers, so that no state
# change leaves a pending log note in the daemon.
todo='#+TODO: TODO QUEUED PLANNED INPROCESS WAITING DELEGATED | CLOSEOUT DONE CANCELED'
# Insert TEXT, check the boxes whose labels are listed after it with C-c C-c
# (one per argument, in order), and return the heading state after each check
# plus the heading line and box lines at the end.
run() {
  local text=$1; shift
  local labels=""
  for l in "$@"; do labels="$labels \"$l\""; done
  "${E[@]}" --eval "(with-temp-buffer
  (insert \"$text\")
  (org-mode)
  (let ((org-log-done nil) (org-log-repeat nil) (inhibit-interaction t) out)
    (dolist (label (list $labels))
      (goto-char (point-min))
      (re-search-forward (concat \"\\\\[.\\\\] \" label \"\$\"))
      (my/org-toggle-checkbox-three-state nil)
      (goto-char (point-min))
      (re-search-forward org-heading-regexp)
      (push (or (org-get-todo-state) \"none\") out))
    (goto-char (point-min))
    (re-search-forward org-heading-regexp)
    (substring-no-properties
     (string-join (append (nreverse out)
                          (list (buffer-substring (line-beginning-position) (point-max))))
                  \" | \"))))"
}
check() {
  if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1"; echo "  got:      $2"; echo "  expected: $3"; fail=1; fi
}
plain="$todo\n* TODO Probe [%]\n- [ ] a\n- [ ] b\n- [ ] c\n"
check "first box under a TODO heading sets INPROCESS; last box sets DONE" \
  "$(run "$plain" a b c)" \
  '"INPROCESS | INPROCESS | DONE | * DONE Probe [100%]\n- [X] a\n- [X] b\n- [X] c\n"'
repeat="$todo\n* TODO Probe [/]\nSCHEDULED: <2026-11-28 Sat +1w>\n:PROPERTIES:\n:RESET_CHECK_BOXES: t\n:END:\n- [ ] a\n- [ ] b\n"
check "repeating heading: first box sets INPROCESS; last box repeats it back to TODO with boxes cleared" \
  "$(run "$repeat" a b)" \
  '"INPROCESS | TODO | * TODO Probe [0/2]\nSCHEDULED: <2026-12-05 Sat +1w>\n:PROPERTIES:\n:RESET_CHECK_BOXES: t\n:END:\n- [ ] a\n- [ ] b\n"'
waiting="$todo\n* WAITING Probe [/]\n- [ ] a\n- [ ] b\n"
check "a WAITING heading stays WAITING when one box is checked" \
  "$(run "$waiting" a)" \
  '"WAITING | * WAITING Probe [1/2]\n- [X] a\n- [ ] b\n"'
nokw="#+TODO: TODO | DONE\n* TODO Probe [/]\n- [ ] a\n- [ ] b\n"
check "a TODO heading in a buffer without INPROCESS stays TODO" \
  "$(run "$nokw" a)" \
  '"TODO | * TODO Probe [1/2]\n- [X] a\n- [ ] b\n"'
exit $fail
