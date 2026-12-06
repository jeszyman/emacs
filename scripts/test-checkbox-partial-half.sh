#!/usr/bin/env bash
# Live check for Base Emacs > Org-mode > Checkboxes: a [-] box counts as half a
# checked box in checkbox cookies.  Runs against the running daemon in
# temporary buffers, and also checks the tangled public_config.el.
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
E=(emacsclient --socket-name "$HOME/.emacs.d/server/server")
fail=0
if grep -q "^(defun js/org-checkbox-count-partial-half" "$here/emacs/public_config.el"; then
  echo "PASS: public_config.el defines js/org-checkbox-count-partial-half"
else
  echo "FAIL: public_config.el does not define js/org-checkbox-count-partial-half"; fail=1
fi
# Insert TEXT, update every cookie, and return the heading line and the
# line holding the item cookie.
run() {
  "${E[@]}" --eval "(with-temp-buffer
  (insert \"$1\")
  (org-mode)
  (org-update-checkbox-count t)
  (goto-char (point-min))
  (substring-no-properties
   (concat (buffer-substring (line-beginning-position) (line-end-position))
           \" | \"
           (progn (re-search-forward \"Charge\")
                  (buffer-substring (line-beginning-position) (line-end-position))))))"
}
check() {
  if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1"; echo "  got:      $2"; echo "  expected: $3"; fail=1; fi
}
list='- [-] Wash\n- [X] Clip\n- [X] Trim\n- [%s] Charge [/]\n  - [ ] Watch\n  - [ ] Boox\n  - [%s] headphones\n    - [%s] Bone\n    - [ ] Swim\n    - [ ] Buds\n    - [ ] Noise\n'
head='* TODO Weekly [%]\n:PROPERTIES:\n:COOKIE_DATA: recursive\n:END:\n'
# shellcheck disable=SC2059
check "one hand-set [-] and 2 [X] of 11 boxes: 2.5/11 shows as 22%" \
  "$(run "$head$(printf -- "$list" ' ' ' ' ' ')")" \
  '"* TODO Weekly [22%] | - [ ] Charge [0/7]"'
# shellcheck disable=SC2059
check "one earbud checked also makes Charge and headphones [-]: 4.5/11 shows as 40%" \
  "$(run "$head$(printf -- "$list" '-' '-' 'X')")" \
  '"* TODO Weekly [40%] | - [-] Charge [1/7]"'
check "an [n/m] cookie prints the whole part of a half count" \
  "$(run '* TODO Pair [/]\n- [X] a\n- [-] b\n- [ ] Charge [/]\n')" \
  '"* TODO Pair [1/3] | - [ ] Charge [0/0]"'
exit $fail
