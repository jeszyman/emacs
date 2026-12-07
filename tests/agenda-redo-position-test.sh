#!/usr/bin/env bash
# agenda-redo-position-test.sh --- a new agenda opens at its first line; r and g keep point on its line
# Run: tests/agenda-redo-position-test.sh   (exit 0 = pass)
# Window start and the point move that a forced window start causes happen only
# in redisplay, which batch Emacs never runs, so this drives `emacs -nw -Q' in a
# detached tmux server on its own socket and talks to it through emacsclient.
# It loads only js/agenda-scroll-to-top and its add-hook form from the tangled
# public_config.el.
set -euo pipefail

emacs=/usr/local/bin/emacs
here=$(cd "$(dirname "$0")" && pwd)
config="$here/../emacs/public_config.el"
tmp=$(mktemp -d)
name="agenda-redo-test-$$"
trap 'tmux -L "$name" kill-server 2>/dev/null || true; rm -rf "$tmp"' EXIT

today=$(date +"%Y-%m-%d %a")
{
  echo "* Items"
  for i in $(seq -w 1 120); do
    echo "** TODO item $i"
    if [ "$i" -le 50 ]; then echo "SCHEDULED: <$today>"; fi
  done
} > "$tmp/items.org"

cat > "$tmp/setup.el" <<EOF
(require 'org-agenda)
(setq org-agenda-files '("$tmp/items.org")
      org-agenda-window-setup 'current-window
      org-agenda-custom-commands
      '(("Z" "two todo blocks" ((todo "TODO") (alltodo "")))
        ("Y" "date block taller than the window, then todos"
         ((agenda "" ((org-agenda-span 1))) (alltodo "")))))
(with-temp-buffer
  (insert-file-contents "$config")
  (condition-case nil
      (while t
        (let ((form (read (current-buffer))))
          (when (or (equal (seq-take form 2) '(defun js/agenda-scroll-to-top))
                    (and (eq (car-safe form) 'add-hook)
                         (equal (nth 2 form) '(function js/agenda-scroll-to-top))))
            (eval form t))))
    (end-of-file nil)))
(defun agtest-state ()
  (redisplay t)
  (list (line-number-at-pos (point)) (line-number-at-pos (window-start))))
(defun agtest-after (keys)
  "Put point on line 60, row 10 of the window, press KEYS; return (point-line start-line)."
  (goto-char (point-min)) (forward-line 59) (recenter 10)
  (agtest-state)
  (execute-kbd-macro keys)
  (agtest-state))
(defun agtest-priority (key)
  "Open view KEY, put point on line 60 at row 10, set priority A; return the window start
line before and after and the point line after."
  (org-agenda nil key)
  (goto-char (point-min)) (forward-line 59) (recenter 10)
  (let ((before (agtest-state)))
    (execute-kbd-macro ",A")
    (let ((after (agtest-state)))
      (format "%d %d %d" (cadr before) (cadr after) (car after)))))
(defun agtest-run (key)
  (org-agenda nil key)
  (let* ((open (agtest-state))
         (r (agtest-after "r"))
         (g (agtest-after "g")))
    (format "%s %d %d %d %d %d %d" key (car open) (cadr open) (car r) (cadr r) (car g) (cadr g))))
(setq server-name "$name")
(server-start)
EOF

tmux -L "$name" new-session -d -x 100 -y 30 "$emacs -nw -Q -l $tmp/setup.el"
for _ in $(seq 1 50); do
  emacsclient -s "$name" --eval t >/dev/null 2>&1 && break
  sleep 0.2
done

fail=0
for key in Z Y; do
  out=$(emacsclient -s "$name" --eval "(agtest-run \"$key\")" | tr -d '"')
  read -r k open_pt open_ws r_pt r_ws g_pt g_ws <<< "$out"
  check() { # label actual expected
    if [ "$2" = "$3" ]; then echo "ok   $k $1: $2"; else echo "FAIL $k $1: got $2, want $3"; fail=1; fi
  }
  check "open: point line" "$open_pt" 1
  check "open: window start line" "$open_ws" 1
  check "r: point line" "$r_pt" 60
  check "g: point line" "$g_pt" 60
done
# Setting a priority redraws the edited line and runs the finalize hook narrowed to it;
# the window must stay where it was (2026-12-07: each priority change in Xz scrolled the
# edited line to the top of the window).
out=$(emacsclient -s "$name" --eval '(agtest-priority "Z")' | tr -d '"')
read -r ws_before ws_after pt_after <<< "$out"
if [ "$ws_after" = "$ws_before" ]; then echo "ok   Z priority: window start line $ws_after"; else echo "FAIL Z priority: window start line moved from $ws_before to $ws_after"; fail=1; fi
if [ "$pt_after" = 60 ]; then echo "ok   Z priority: point line 60"; else echo "FAIL Z priority: point line $pt_after, want 60"; fail=1; fi
exit $fail
