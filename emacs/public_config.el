(defun js/org-at-id-nosteal (id fn)
  "Call FN with point at org entry ID. Never touches windows, frames, or folds.
For programmatic edits from emacsclient --eval. Saves the buffer.
A prompt opened inside an --eval blocks every emacsclient call until someone answers it
in the Emacs frame, so FN runs with `inhibit-interaction': any minibuffer read signals
instead, and the call returns \"ERROR: ...\" with FN's edits undone, so the buffer is as
it was before the call (an unmodified buffer stays unmodified).
State-change notes are logged as timestamps and written at once (no *Org Note* buffer),
and a changed-on-disk file is reread without asking."
  (condition-case err
      (let* ((inhibit-interaction t)
             (org-inhibit-logging 'note)
             (query-about-changed-file nil)
             (m (org-id-find id 'marker)))
        (unless m (error "js/org-at-id-nosteal: no entry with ID %s" id))
        ;; org-roam's advice on `org-id-find' returns the position stored in its
        ;; database, which lags an edit that shifts the text; when the marker sits
        ;; in another entry, move it to the entry that holds ID.
        (unless (equal (org-entry-get m "ID") id)
          (let ((pos (with-current-buffer (marker-buffer m)
                       (org-with-wide-buffer (org-find-entry-with-id id)))))
            (unless pos
              (error "js/org-at-id-nosteal: no entry with ID %s in %s" id (buffer-name (marker-buffer m))))
            (set-marker m pos (marker-buffer m))))
        (unwind-protect
            (with-current-buffer (marker-buffer m)
              ;; A region left active in the buffer would make org-schedule,
              ;; org-todo and org-set-tags act on every heading inside it.
              (let ((mark-active nil)
                    ;; An error inside FN (a prompt under `inhibit-interaction')
                    ;; can stop a multi-step edit such as a repeating DONE halfway;
                    ;; the change group lets the error path undo what FN wrote.
                    (group (prepare-change-group))
                    (was-modified (buffer-modified-p))
                    (finished nil))
                (unwind-protect
                    (progn
                      (activate-change-group group)
                      (prog1
                          (org-with-wide-buffer
                           (goto-char m)
                           (prog1 (funcall fn)
                             ;; `org-add-log-setup' adds the note to the global hook; the
                             ;; buffer's own `post-command-hook' is buffer-local, so check both.
                             (when (or (memq 'org-add-log-note post-command-hook)
                                       (memq 'org-add-log-note (default-value 'post-command-hook)))
                               (org-add-log-note))
                             (let ((inhibit-message t)) (save-buffer))))
                        (setq finished t)))
                  (if finished
                      (accept-change-group group)
                    (cancel-change-group group)
                    (unless was-modified (set-buffer-modified-p nil))))))
          (move-marker m nil)))
    (error (format "ERROR: %S" err))))
;; Base Emacs
;; - Frozen Emacs: =pkill -USR2 emacs=

(remove-hook 'before-save-hook #'org-table-recalculate-buffer-tables)

;; Store =file:= links as absolute paths so LaTeX/beamer export resolves =\includegraphics= from the aux build dir, not the org file's directory.

(setq org-link-file-path-type 'absolute)
(advice-add 'revert-buffer :around
  (lambda (orig &rest args)
    (if (derived-mode-p 'org-mode)
        (org-fold-save-outline-visibility t
          (apply orig args))
      (apply orig args)))
  '((name . org/preserve-outline-visibility)))
;; Performance
;; GC tuning is handled by gcmh (see Package configuration). =read-process-output-max= raises how much Emacs reads from a subprocess per cycle, which helps vterm, the Claude Code MCP websocket, and LSP throughput.

(setq read-process-output-max (* 1024 1024)) ;; 1 MB

;; Bidirectional-text scanning runs on every redisplay. Forcing left-to-right and disabling the bracket-pairing algorithm skips it, which matters for the multi-megabyte org agenda files that stay open all session. Pattern from [[https://codeberg.org/ashton314/emacs-bedrock/][emacs-bedrock]].

(setq-default bidi-paragraph-direction 'left-to-right)
(setq bidi-inhibit-bpa t)

;; When scroll commands arrive faster than redisplay can keep up, Emacs skips fontifying the screens scrolled past, which keeps fast scrolling responsive in the large org files. Pattern from [[https://www.jamescherti.com/emacs-user-interface-better-responsiveness-and-latency/][James Cherti]].

(setq fast-but-imprecise-scrolling t)
;; Dired
;; - whenever you open a new directory in Dired, the old Dired buffer is automatically killed

(setq dired-kill-when-opening-new-dired-buffer t)
(setq dired-dwim-target t)

;; - when listing files:

(setq dired-listing-switches "-alh")

;;   -a → show all files, including dotfiles (. and ..).
;;   - -l → use long listing format (permissions, owner, size, modification time).
;;   -h → show file sizes in “human-readable” units (e.g. 1K, 2M, 3G).
;; - Open files using [[id:05e700d9-77cc-4aef-b310-164c267274d0][xdg-utils]]

    (defun my/dired-open-xdg ()
      "Open file at point with xdg-open."
      (interactive)
      (let ((file (dired-get-file-for-visit)))
	(start-process "xdg-open" nil "xdg-open" file)))

    ;; Bind to a key in dired-mode
    (with-eval-after-load 'dired
      (define-key dired-mode-map (kbd "E") #'my/dired-open-xdg))
;; Needed in --batch
;; Code that needs to be tangled both here and into custom inits for batch export
;; #+name need_in_batch

(setq large-file-warning-threshold most-positive-fixnum) ; disable large file warning
(setq-default cache-long-scans nil)
;; Comint

(setq comint-scroll-to-bottom-on-output t
      comint-move-point-for-output t)
;; Appearance

; ---   General   --- ;
; ------------------- ;

(setq frame-background-mode 'dark)
(setq inhibit-splash-screen t)
(setq redisplay-skip-fontification-on-input t)

; ---   Zoom preservation   --- ;
; ----------------------------- ;

;; Preserve text-scale (C-x C-+/C--) across buffer reverts
(defvar my/text-scale-cache (make-hash-table :test 'equal))

(defun my/save-text-scale ()
  (when (and text-scale-mode (not (zerop text-scale-mode-amount)))
    (puthash (buffer-file-name) text-scale-mode-amount my/text-scale-cache)))

(defun my/restore-text-scale ()
  (when-let ((amount (gethash (buffer-file-name) my/text-scale-cache)))
    (text-scale-set amount)
    (remhash (buffer-file-name) my/text-scale-cache)))

(add-hook 'before-revert-hook #'my/save-text-scale)
(add-hook 'after-revert-hook #'my/restore-text-scale)

; ---   Windows   --- ;
; ------------------- ;

;; Remove bars:
(menu-bar-mode -1)
(tool-bar-mode -1)
(scroll-bar-mode 'right) ;; Place scroll bar on the right side
(scroll-bar-mode -1)

;; Scroll by pixel instead of by line, so the mouse wheel and touchpad move
;; through a tall inline image in steps instead of skipping it in one jump
(pixel-scroll-precision-mode 1)

;; C-n / C-p and the up/down arrows: scroll by pixels through a line taller than the space left in
;; the window (an inline image) instead of jumping past it in one step.
;; Plain `next-line' re-centers when point leaves the window, and window-start
;; cannot sit partway into a line without a pixel offset (vscroll).
(defvar my/pixel-line-goal-column 0
  "Visual column kept across consecutive `my/next-line-pixel' and
`my/previous-line-pixel' presses.")

(defun my/line-fully-visible-p (pos)
  "Non-nil if the screen line at POS is entirely inside the selected window."
  (let ((vis (pos-visible-in-window-p pos nil t)))
    (and vis (null (nth 2 vis)))))

(defun my/pixel-line-move (n)
  "Move point N (1 or -1) screen lines, scrolling by one line height in
pixels first while the target line is not fully in the window.
`line-move' resets the window's vscroll, so point moves with
`vertical-motion' instead."
  (unless (memq last-command '(my/next-line-pixel my/previous-line-pixel))
    (setq my/pixel-line-goal-column (car (posn-col-row (posn-at-point)))))
  (let ((target (save-excursion (and (= (vertical-motion n) n) (point)))))
    (when (and target (not (my/line-fully-visible-p target)))
      (if (> n 0)
          (pixel-scroll-precision-scroll-down (default-line-height))
        (pixel-scroll-precision-scroll-up (default-line-height))))
    (cond
     ((null target) (if (> n 0) (next-line 1) (previous-line 1)))
     ((not (my/line-fully-visible-p target)))
     (t (vertical-motion (cons my/pixel-line-goal-column n))))
    ;; Once a text line is back at the window top, scroll off the pixel
    ;; offset left over from the tall line so that line is not cut off.
    ;; `pos-visible-in-window-p' gives (X Y RTOP RBOT ROWH VPOS) for a
    ;; partly visible line; its full height is RTOP + ROWH + RBOT.
    (let* ((vs (window-vscroll nil t))
           (vis (pos-visible-in-window-p (window-start) nil t))
           (full (and (nth 4 vis) (+ (nth 2 vis) (nth 3 vis) (nth 4 vis)))))
      (when (and (> vs 0) full (<= full (default-line-height)))
        (if (> n 0)
            (pixel-scroll-precision-scroll-down (- full vs))
          (pixel-scroll-precision-scroll-up vs))))))

(defun my/next-line-pixel (&optional arg)
  "Like `next-line', but scroll by pixels through lines taller than the
space left in the window instead of jumping past them."
  (interactive "p")
  (if (eq arg 1) (my/pixel-line-move 1) (next-line arg)))

(defun my/previous-line-pixel (&optional arg)
  "Like `previous-line', but scroll by pixels through lines taller than
the space left in the window instead of jumping past them."
  (interactive "p")
  (if (eq arg 1) (my/pixel-line-move -1) (previous-line arg)))

(global-set-key (kbd "C-n") #'my/next-line-pixel)
(global-set-key (kbd "C-p") #'my/previous-line-pixel)
(global-set-key (kbd "<down>") #'my/next-line-pixel)
(global-set-key (kbd "<up>") #'my/previous-line-pixel)

;
; Fringe- Set finge color to background
;https://emacs.stackexchange.com/a/31944/11502
(set-face-attribute 'fringe nil :background 'unspecified)

; ---   Lines   --- ;
; ----------------- ;

;;
;; Enable visual line mode
(global-visual-line-mode 1)
;; Indent wrapped continuation lines under the list bullet or heading text
;; instead of column 0 (org derives from text-mode)
(add-hook 'text-mode-hook #'visual-wrap-prefix-mode)
;;
;; Line highlighting in all buffers
(global-hl-line-mode t)
;;
;; The highlight covers the one screen line that holds the cursor
(defun js/hl-line-screen-line-range ()
  "Return the range that the current-line highlight covers.
In a buffer that wraps lines at words (`visual-line-mode'), a paragraph is
one line of the file shown over several screen lines, and a highlight of the
whole line would cover the whole paragraph.  There the range is the one
screen line that holds point.  In other buffers it is the line of the file,
as it is without this function."
  (if (bound-and-true-p visual-line-mode)
      (save-excursion
        (cons (progn (beginning-of-visual-line) (point))
              (progn (beginning-of-visual-line 2) (point))))
    (cons (line-beginning-position) (line-beginning-position 2))))

(setq hl-line-range-function #'js/hl-line-screen-line-range)
;;
;; In text buffers the highlight ends at the end of the text
(defun js/hl-line-stop-at-text ()
  "End the current-line highlight of this buffer at the end of the text.
Emacs fills the space after a wrapped screen line with the highlight of the
first character of the next screen line.  A highlight that runs on to the
window edge would therefore also color the end of the screen line above the
highlighted one."
  (unless (member '(:extend nil) (cdr (assq 'hl-line face-remapping-alist)))
    (face-remap-add-relative 'hl-line :extend nil)))

(add-hook 'text-mode-hook #'js/hl-line-stop-at-text)
;;
;; Line numbers
(global-display-line-numbers-mode 0)
;;;
;;; Disable line numbers by buffer
(dolist (mode '(org-mode-hook
                term-mode-hook
                shell-mode-hook
                eshell-mode-hook))
  (add-hook mode (lambda () (display-line-numbers-mode 0))))
;;
(setq-default indicate-empty-lines t)

; Do not wrap lines, but extend them off screen
(setq default-truncate-lines nil)

;; no line numbers
(setq global-linum-mode nil)

; ---   Syntax Highlighting   --- ;
; ------------------------------- ;

;; When enabled, any matching parenthesis is highlighted
(show-paren-mode)
;; When the opening delimiter is scrolled off screen, show its line in an
;; overlay at the top of the window
(setq show-paren-context-when-offscreen 'overlay)
;;
;; Enables highlighting of the region whenever the mark is active
(transient-mark-mode 1)

; ---   Code   --- ;
; ---------------- ;

;; Delimiters
(use-package rainbow-delimiters
  :hook (prog-mode . rainbow-delimiters-mode))

; ---   Faces   --- ;
; ----------------- ;

;; ?Fix broken face inheritance
(let ((faces (face-list)))
  (dolist (face faces)
    (let ((inh (face-attribute face :inherit)))
      (when (not (memq inh faces))
        (set-face-attribute face nil :inherit nil)))))

; ---   Text   --- ;
; ---------------- ;

;https://emacs.stackexchange.com/questions/72483/how-to-define-consult-faces-generically-for-minibuffer-highlighting-that-fits-wi
(global-hl-line-mode 1)
(set-face-attribute 'highlight nil :background "#294F6E")
;; Tramp

(setq tramp-default-method "ssh")

(defadvice tramp-completion-handle-file-name-all-completions
  (around dotemacs-completion-docker activate)
  "(tramp-completion-handle-file-name-all-completions \"\" \"/docker:\" returns
    a list of active Docker container names, followed by colons."
  (if (equal (ad-get-arg 1) "/docker:")
      (let* ((dockernames-raw (shell-command-to-string "docker ps | awk '$NF != \"NAMES\" { print $NF \":\" }'"))
             (dockernames (cl-remove-if-not
                           #'(lambda (dockerline) (string-match ":$" dockerline))
                           (split-string dockernames-raw "\n"))))
        (setq ad-return-value dockernames))
    ad-do-it))

; https://emacs.stackexchange.com/questions/29286/tramp-unable-to-open-some-files
(setq tramp-copy-size-limit 10000000)
;; Key bindings

; ASCII Arrows

; ---   ASCII Arrows   --- ;
; ------------------------ ;

(global-set-key (kbd "C-<right>") (lambda () (interactive) (insert "\u2192")))
(global-set-key (kbd "C-<up>") (lambda () (interactive) (insert "\u2191")))

; ---   Disable Keys   --- ;
; ------------------------ ;

;; Minimize
(global-unset-key (kbd "C-z"))
;; Print
(global-unset-key (kbd "s-p"))

(global-set-key (kbd "C-S-n")
		(lambda () (interactive) (next-line 10)))
(global-set-key (kbd "C-S-p")
		(lambda () (interactive) (next-line -10)))

;; Repeat the last key of a prefix sequence without the prefix:
;; C-x o o o, C-x { { {
(repeat-mode 1)
;; On-save hooks and backup
;; Three backup mechanisms are active, each covering a different failure mode:

;; | Mechanism      | Location                     | Trigger                        | Naming                         | Recovery use                                |
;; |----------------+------------------------------+--------------------------------+--------------------------------+---------------------------------------------|
;; | Backup files   | =~/.emacs.d/backup-save-list/= | Each =save-buffer=               | =!path!to!file~= (up to 20 kept) | Recover from bad saves or destructive edits |
;; | Auto-save      | =~/.emacs.d/auto-save-list/=   | Periodic (idle timer / crash)  | =#!path!to!file#=                | Recover from crashes or unsaved work        |
;; | Version backup | =~/.emacs.d/backup-save-list/= | First save of VC-tracked files | =!path!to!file.~N~= (numbered)   | Recover older revisions                     |

;; - *Backup files* (`backup-directory-alist`): on every save, Emacs copies the previous version to =~/.emacs.d/backup-save-list/= with =!=-delimited path encoding. Keeps 20 old versions (`delete-old-versions`). Also covers VC-tracked files (`vc-make-backup-files t`).
;; - *Auto-save files* (`auto-save-file-name-transforms`): Emacs periodically writes unsaved buffer state to =~/.emacs.d/auto-save-list/= using =#=-delimited naming. These are deleted on normal save but survive crashes. Recover with =M-x recover-file=.
;; - *Stale dirs*: =~/repos/org/auto-save-list/= and =~/repos/org/backups/= exist from an older config but are no longer written to. All active backups go to =~/.emacs.d/=.

;; Shorthand for save all buffers
;;  https://stackoverflow.com/questions/15254414/how-to-silently-save-all-buffers-in-emacs
(defun save-all ()
  (interactive)
  (save-some-buffers t))

; ---   Saving And Backup   --- ;
; ----------------------------- ;

; Delete trailing whitespace on save
(add-hook 'before-save-hook
          'delete-trailing-whitespace)

;; Backup process upon save
(setq backup-by-copying t)         ; Copy, don't rename — preserves the original inode
(setq version-control t)           ; Use numbered backups (file.~1~, file.~2~, etc.)
(setq kept-new-versions 20)        ; Keep 20 newest numbered backups
(setq kept-old-versions 5)         ; Keep 5 oldest numbered backups
(setq delete-old-versions t)       ; Auto-delete excess backups without prompting
(setq vc-make-backup-files t)      ; Also back up version-controlled files
(setq backup-directory-alist '(("." . "~/.emacs.d/backup-save-list")))

(setq auto-save-visited-mode t) ; Visited files will be auto-saved

(setq auto-save-file-name-transforms
      `((".*" ,(concat user-emacs-directory "auto-save-list/") t)))
;; Miscellaneous

; ---   Miscellaneous   --- ;
; ------------------------- ;

;https://emacs.stackexchange.com/questions/62419/what-is-causing-emacs-remote-shell-to-be-slow-on-completion
(defun my-shell-mode-setup-function ()
  (when (and (fboundp 'company-mode)
             (file-remote-p default-directory))
    (company-mode -1)))

(add-hook 'shell-mode-hook 'my-shell-mode-setup-function)

;; delete the region when typing, just like as we expect nowadays.
(delete-selection-mode t)

(setq explicit-shell-file-name "/bin/bash")

;; Don't count two spaces after a period as the end of a sentence.
(setq sentence-end-double-space nil)

;; don't check package signatures
;;  https://emacs.stackexchange.com/questions/233/how-to-proceed-on-package-el-signature-check-failure
(setq package-check-signature nil)

;; Avoid nesting exceeds max-lisp-eval-depth error
;;  https://stackoverflow.com/questions/11807128/emacs-nesting-exceeds-max-lisp-eval-depth
(setq max-lisp-eval-depth 1200)

;; allow remembering risky variables
;;  https://emacs.stackexchange.com/questions/10983/remember-permission-to-execute-risky-local-variables
(defun risky-local-variable-p (sym &optional _ignored) nil)

; Disable "buffer is read only" warning
;;https://emacs.stackexchange.com/questions/19742/is-there-a-way-to-disable-the-buffer-is-read-only-warning
(defun my-command-error-function (data context caller)
  "Ignore the buffer-read-only signal; pass the rest to the default handler."
  (when (not (eq (car data) 'buffer-read-only))
    (command-error-default-function data context caller)))

(setq command-error-function #'my-command-error-function)

; Follow symlinks in dired
;;https://emacs.stackexchange.com/questions/41286/follow-symlinked-directories-in-dired
(setq find-file-visit-truename t)
(setq vc-follow-symlinks t)

(setq browse-url-browser-function 'browse-url-generic
      browse-url-generic-program "/usr/bin/brave-browser")

; y or n instead of yes or no
(setopt use-short-answers t)

;; Minibuffer prompts appear in the currently-selected frame, so you
;; don't have to hunt for the frame that triggered the prompt
(setq minibuffer-follows-selected-frame nil)

;; Never prompt for a TAGS file — we use LSP/eglot, not etags
(setq tags-file-name "")
(setq tags-table-list nil)

;; Don't prompt about active processes on exit
(setq confirm-kill-processes nil)

;; Push the external clipboard onto the kill ring before an Emacs kill
;; overwrites it, and skip consecutive duplicate kills
(setq save-interprogram-paste-before-kill t
      kill-do-not-save-duplicates t)

;; Never DNS-probe a path that looks like a hostname during find-file
(setq ffap-machine-p-known 'reject)

;; Allow embark-act and consult commands from inside a minibuffer prompt
(setq enable-recursive-minibuffers t)

;; normal c-c in ansi-term
;; https://emacs.stackexchange.com/questions/32491/normal-c-c-in-ansi-term
(eval-after-load "term"
  '(progn (term-set-escape-char ?\C-c)
          (define-key term-raw-map (kbd "C-c") nil)))

;; allow kill hidden part of line
;;  https://stackoverflow.com/questions/3281581/how-to-word-wrap-in-emacs
(setq-default word-wrap t)

;; auto-refresh if source changes
;;  https://stackoverflow.com/questions/1480572/how-to-have-emacs-auto-refresh-all-buffers-when-files-have-changed-on-disk
(global-auto-revert-mode 1)
;; Use file-change notifications instead of the 5 s poll
(setq auto-revert-avoid-polling t)

;; cal.org is generated by ical2org (cron on beast, Syncthing on pad) and is
;; never hand-edited. When it is rewritten under us, a command touching it in
;; the window before global-auto-revert's 5s poll catches up triggers the GUI
;; prompt "File cal.org changed on disk.  Reread from disk?" (query-about-
;; changed-file defaults to t in Emacs 30). revert-without-query makes Emacs
;; reload it silently instead of asking.
(add-to-list 'revert-without-query "/cal\\.org\\'")

; ---   Frames And Windows   --- ;
; ------------------------------ ;

(setq truncate-partial-width-windows nil)
(setq split-window-preferred-function (quote split-window-sensibly))

; ---   Other   --- ;
; ----------------- ;

(setq require-final-newline nil)

;; #+name: server-eval-noprompt

;; An emacsclient --eval with no frame of its own comes from a script or
;; another program, not from someone at the keyboard. If its code reaches a
;; question about a file that changed on disk, the question opens in whichever
;; frame is selected and every later emacsclient call waits behind it. Inside
;; such an eval: a stale buffer with no unsaved edits is reread from disk
;; without asking (no edits are lost), and a y/n question or the "changed on
;; disk; really edit the buffer?" check signals an error that is returned to
;; the client instead. Clients that open a frame (-c, -t) keep the questions.
;; Advice, not cl-letf: userlock.el autoloads on the first such edit and its
;; defun would replace a temporary function binding; advice survives it.
;; Regression test: scripts/test-server-eval-noprompt.sh (block below).
(defvar jg--server-eval-no-prompts nil
  "Non-nil while a frameless emacsclient --eval runs.")

(defun js/server-eval-refuse-prompt (orig prompt &rest args)
  (if jg--server-eval-no-prompts
      (error "emacsclient --eval refused to ask: %s"
             (string-trim (format "%s" prompt)))
    (apply orig prompt args)))

(defun js/server-eval-refuse-supersession (orig filename)
  (if jg--server-eval-no-prompts
      (signal 'file-supersession
              (list "File changed on disk since visited; emacsclient --eval did not edit the buffer"
                    filename))
    (funcall orig filename)))

(defun js/server-eval-without-prompts (orig expr proc)
  (if (and proc (process-get proc 'frame))
      (funcall orig expr proc)
    (let ((jg--server-eval-no-prompts t)
          (revert-without-query '(".")))
      (funcall orig expr proc))))

(advice-add 'yes-or-no-p :around #'js/server-eval-refuse-prompt)
(advice-add 'y-or-n-p :around #'js/server-eval-refuse-prompt)
(advice-add 'ask-user-about-supersession-threat :around #'js/server-eval-refuse-supersession)
(advice-add 'server-eval-and-print :around #'js/server-eval-without-prompts)

;; An emacsclient run under a timeout (the Claude Code edit hooks use 3 s) is
;; killed while the daemon is still busy; when the daemon then writes the reply,
;; process-send-string fails with EPIPE and Emacs raises "process server <N> no
;; longer connected to pipe; closed it" into the echo area and *Messages*. The
;; eval has already run and nothing can read the reply, so the error is dropped.
;; Live check: scripts/test-server-send-dead-client.sh (block below).
(defun js/server-send-string-ignore-dead-client (orig proc string)
  (condition-case err
      (funcall orig proc string)
    (error (unless (string-match-p "no longer connected to pipe"
                                   (error-message-string err))
             (signal (car err) (cdr err))))))

(advice-add 'server-send-string :around #'js/server-send-string-ignore-dead-client)
(defun toggle-theme ()
  "Toggle between dark and light themes."
  (interactive)
  (if (custom-theme-enabled-p 'manoj-dark)
      (progn
        (disable-theme 'manoj-dark)
        (load-theme 'leuven t))
    (progn
      (disable-theme 'leuven)
      (load-theme 'manoj-dark t))))
(setq create-lockfiles nil)
;; (open-texdoc-in-background)

(defun open-texdoc-in-background (docname)
  "Open a TEXDOC for DOCNAME in the background and close the terminal."
  (interactive "sEnter the name of the document: ")
  (let ((term-buffer (ansi-term "/bin/bash")))
    (with-current-buffer term-buffer
      (term-send-raw-string (concat "texdoc " docname "\n"))
      (term-send-raw-string "sleep 2; exit\n")
      (set-process-sentinel
       (get-buffer-process term-buffer)
       (lambda (process signal)
         (when (or (string= signal "finished\n")
                   (string= signal "exited\n"))
           (kill-buffer (process-buffer process)))))
      (bury-buffer))))
;; PDF annotation
;; Extract highlights and comments from a PDF into a temporary org buffer.
;; When point is on an org-cite reference, resolves the PDF automatically via =citar=.
;; Requires =pdfannots= on PATH (=pip install pdfannots=).

(defun my/pdf-from-cite-at-point ()
  "Return the PDF path for the org-cite key at point, or nil if not on a citation.
citar-get-files returns a hash-table keyed by citekey; extract the list with gethash."
  (when-let* ((elem (org-element-context))
              (_ (eq (org-element-type elem) 'citation-reference))
              (key (org-element-property :key elem))
              (files-hash (let ((inhibit-message t) (message-log-max nil))
                            (citar-get-files (list key))))
              (files (gethash key files-hash))
              (pdf (seq-find (lambda (f) (string-match-p "\\.pdf\\'" f)) files)))
    pdf))
(defun my/extract-pdf-annotations (pdf-file)
  "Extract highlights and comments from PDF-FILE into a temporary org buffer.
When point is on an org-cite reference, resolves the PDF automatically via citar.
Requires pdfannots to be installed and on PATH."
  (interactive
   (list (or (my/pdf-from-cite-at-point)
             (read-file-name "PDF file: " nil nil t nil
                             (lambda (f) (string-match-p "\\.pdf\\'" f))))))
  (let* ((output (shell-command-to-string
                  (concat "pdfannots " (shell-quote-argument (expand-file-name pdf-file)))))
         (buf (get-buffer-create "*pdf-annotations*")))
    (with-current-buffer buf
      (erase-buffer)
      (org-mode)
      (insert (format "#+title: Annotations: %s\n\n" (file-name-nondirectory pdf-file)))
      (insert output))
    (switch-to-buffer buf)))
;; Make header regions read-only via tag

(defun org-mark-readonly ()
  (interactive)
  (let ((buf-mod (buffer-modified-p)))
    (org-map-entries
     (lambda ()
       (org-mark-subtree)
       (add-text-properties (region-beginning) (region-end) '(read-only t)))
     "read_only")
    (unless buf-mod
      (set-buffer-modified-p nil))))

(defun org-remove-readonly ()
  (interactive)
  (let ((buf-mod (buffer-modified-p)))
    (org-map-entries
     (lambda ()
       (let* ((inhibit-read-only t))
     (org-mark-subtree)
     (remove-text-properties (region-beginning) (region-end) '(read-only t))))
     "read_only")
    (unless buf-mod
      (set-buffer-modified-p nil))))

(add-hook 'org-mode-hook 'org-mark-readonly)
;; Protect text regions as read-only
;; https://chatgpt.com/c/fe962d8c-eb34-42fe-b362-032a61d8b728

(defun make-region-read-only (start end)
  (interactive "*r")
  (let ((inhibit-read-only t))
    (put-text-property start end 'read-only t)
    (put-text-property start end 'font-lock-face '(:background "#8B0000"))))

(defun make-region-read-write (start end)
  (interactive "*r")
  (let ((inhibit-read-only t))
    (put-text-property start end 'read-only nil)
    (remove-text-properties start end '(font-lock-face nil))))
;; Shell

(defun dont-ask-to-kill-shell-buffer ()
  "Don't ask for confirmation when killing *shell* buffer."
  (let ((buffer-name (buffer-name)))
    (when (string-equal buffer-name "*shell*")
      (setq kill-buffer-query-functions
            (delq 'process-kill-buffer-query-function
                  kill-buffer-query-functions)))))

(add-hook 'shell-mode-hook 'dont-ask-to-kill-shell-buffer)
;; cua-mode

(cua-mode t)
(defun js/cua-paste-clean (orig-fun &rest args)
  "When called with C-u prefix, paste with line breaks replaced by spaces."
  (if current-prefix-arg
      (let ((clipboard-content (current-kill 0)))
        (insert (replace-regexp-in-string "\n" " " clipboard-content)))
    (apply orig-fun args)))

(advice-add 'cua-paste :around #'js/cua-paste-clean)
;; Emacs caches the X clipboard selection (gui--last-selected-text-clipboard)
;; and returns stale text when an external app overwrites CLIPBOARD after
;; Emacs last set it.  Fix: clear the cache before every paste so
;; gui-get-selection always re-queries X via native protocol.
;; Using gui-get-selection instead of shelling out to xclip avoids
;; subprocess hangs in some frames.
(setq interprogram-paste-function
      (lambda ()
        (setq gui--last-selected-text-clipboard nil)
        (condition-case nil
            (let ((text (gui-get-selection 'CLIPBOARD 'UTF8_STRING)))
              (when (and (stringp text) (> (length text) 0)
                         (not (string= text (or (car kill-ring) ""))))
                (substring-no-properties text)))
          (error nil))))
;; remove-blank-lines

(defun remove-blank-lines ()
  "Remove all blank lines (including lines with only whitespace) in the current buffer."
  (interactive)
  (save-excursion
    (goto-char (point-min))
    (flush-lines "^[[:space:]]*$")))
;; Window navigation

;; Focus on another split in one step: switch to next window, then make it the
;; only visible window. Replaces the two-step C-x o then C-x 1 sequence.
(defun my/other-window-only ()
  "Switch to the next window and delete all others."
  (interactive)
  (other-window 1)
  (delete-other-windows))

;; C-x O (capital O) — distinct from the built-in C-x o (other-window)
(global-set-key (kbd "C-x O") #'my/other-window-only)
;; key-chord "oo" for fast single-handed access
(key-chord-define-global "OO" #'my/other-window-only)
;; Startup

(require 'org)
(setq org-startup-folded t)
(setq org-startup-with-inline-images t)
(setq org-hide-emphasis-markers t)
;; Custom inline marks

;; Registry-driven inline markup (modeled on John Kitchin's [[https://github.com/jkitchin/scimax/blob/master/scimax-editmarks.org][scimax-editmarks]], rebuilt lean). Each mark wraps text as =<SIGIL{ text }SIGIL>=. The red highlight has no sigil, and the note has a tilde in place of both the sigil and the brace. Typing a mark's shortcut (for example ~org.hl~ for the red highlight) expands it at once into an empty mark with the cursor inside, and its key chord wraps the selected text in the mark. The delimiters show while the cursor is inside a mark and hide when you move away (reveal-on-cursor, so the hiding never fights the live yasnippet field). Each mark is a single row in =js/org-marks=; adding a mark is a one-row change. A mark must not cross an Org element boundary or nest. A mark is written on one line, except the guide, which may run over several lines.

;; | Type             | Typed shortcut | Key chord   | Sigil  | Role                | Export (LaTeX / HTML)             | Claude in a review round                        |
;; |------------------+----------------+-------------+--------+---------------------+-----------------------------------+-------------------------------------------------|
;; | <12>             | <8>            | <6>         | <6>    | <8>                 | <8>                               | <10>                                            |
;; | highlight red    | org.hl         | HH r        | (none) | everyday marker     | colorbox / background span        | none                                            |
;; | highlight yellow | org.hy         | HH y        | y      | everyday marker     | colorbox / background span        | none                                            |
;; | highlight green  | org.hg         | HH g        | g      | everyday marker     | colorbox / background span        | wraps the text it changed in the round          |
;; | strong           | org.hi         | HH i        | i      | loud / urgent       | bright colorbox / background span | none                                            |
;; | strike           | org.hx         | HH x        | x      | cut / delete / done | sout / s                          | none                                            |
;; | key              | org.hb         | HH b        | b      | emphasis / key term | bold colored / strong             | none                                            |
;; | note             | org.note       | NN, or HH c | ~      | aside, recedes      | todo margin note / orange span    | carries out the correction and deletes the note |
;; | guide            | org.ho         | HH o        | o      | guide for a section | left out                          | reads it before it writes the section, keeps it |

;; A guide holds what a section of a report must do: its outline, its style directives, and notes on it. It is written as a paragraph of its own in the body of a heading, with a blank line above and below it, and it governs that heading and every heading below it. A guide may run over several lines, so Enter can be pressed inside it. It ends at its closing =}o>=, which must come before the next blank line or heading. A guide stays in the file across review rounds, and no export prints it. Claude is shown the guides of a section before it writes there and cannot remove one ([[file:~/.claude/hooks/lib/section_guide.py][section_guide.py]]). The report export ([[file:~/repos/html/scripts/emacs_export_header_to_markdown.py][emacs_export_header_to_markdown.py]]) deletes the guides from its own copy of the text and stops on an unclosed guide.

;; A guide that opens with an id link, such as =<o{[[id:UUID][Results report: Introduction]]}o>=, stands for the guide written under the linked heading. The text of a guide that several reports share is then kept once, under a heading of the module, and each report holds the link. Emacs draws the linked heading's guide text under the link in the guide's color, and draws it again when the file that holds the text is saved or reverted. The drawn text is not part of the buffer, so it is changed under the linked heading, and a search in the report does not find it. Text of the report's own follows the link in the same mark or stands in a second guide. Claude is shown the linked heading's guide text before it writes the section, and its write is refused while the linked heading cannot be found or holds no guide.

;; In-buffer styling: red/yellow/green highlights are highlighter-pen (muted fill + matching underline); strong is a bright amber fill; strike is a red strike-through; key is bold blue ink; note is muted slate-grey italic; guide is purple italic.

;; Faces, one per mark.

(defface js/org-mark-comment-face
  '((t :foreground "#5c6370" :slant italic))
  "Comment / note, <~ ... ~>: muted slate-grey, recedes.")

;; Highlights use a highlighter-pen look: a muted fill of the hue plus a
;; brighter underline of the same hue -- reads like a marker swipe on a dark
;; theme, and the underline keeps it legible where a flat dark fill would not.
(defface js/org-mark-hl-red-face
  '((t :background "#3d1f22" :underline (:color "#e06c75" :style line)))
  "Red highlight, <{ ... }>.")

(defface js/org-mark-hl-yellow-face
  '((t :background "#3d3d1f" :underline (:color "#fff176" :style line)))
  "Yellow highlight, <y{ ... }y>.")

(defface js/org-mark-hl-green-face
  '((t :background "#243d1f" :underline (:color "#aed581" :style line)))
  "Green highlight, <g{ ... }g>.")

(defface js/org-mark-strong-face
  '((t :background "#ffd54f" :foreground "black"))
  "Strong / loud highlight -- classic bright fill, <i{ ... }i>.")

(defface js/org-mark-strike-face
  '((t :strike-through "#e06c75" :foreground "#9aa0a6"))
  "Strike: cut / delete / done, <x{ ... }x>.")

(defface js/org-mark-key-face
  '((t :foreground "#61afef" :weight bold))
  "Key term / emphasis -- bold colored ink, no fill, <b{ ... }b>.")

(defface js/org-mark-guide-face
  '((t :foreground "#c678dd" :slant italic))
  "Guide for a section, <o{ ... }o>: purple italic ink, no fill.")

;; The registry: each row is (NAME :open :close :face :export).

(defvar js/org-marks
  '((comment   :open "<~"  :close "~>"  :face js/org-mark-comment-face   :export js/org-mark-export-comment)
    (hl-red    :open "<{"  :close "}>"  :face js/org-mark-hl-red-face    :export js/org-mark-export-hl-red)
    (hl-yellow :open "<y{" :close "}y>" :face js/org-mark-hl-yellow-face :export js/org-mark-export-hl-yellow)
    (hl-green  :open "<g{" :close "}g>" :face js/org-mark-hl-green-face  :export js/org-mark-export-hl-green)
    (strong    :open "<i{" :close "}i>" :face js/org-mark-strong-face    :export js/org-mark-export-strong)
    (strike    :open "<x{" :close "}x>" :face js/org-mark-strike-face    :export js/org-mark-export-strike)
    (key       :open "<b{" :close "}b>" :face js/org-mark-key-face       :export js/org-mark-export-key)
    (guide     :open "<o{" :close "}o>" :face js/org-mark-guide-face     :export js/org-mark-export-guide :multiline t))
  "Registry of custom inline Org marks.
Each entry is (NAME :open STR :close STR :face FACE :export FN).  FN is
called with (CONTENT BACKEND) and returns the replacement string emitted
at export, normally an @@backend:...@@ snippet so Org passes backend code
through untouched.  Marks are single-line and must not cross Org element
boundaries or nest.  An entry with :multiline t may run over several lines
of one paragraph: a blank line or a heading before its closing delimiter
leaves it unclosed.")

(defconst js/org-marks--multiline-char
  "\\(?:.\\|\n\\(?:[ \t]+[^ \t\n]\\|[^* \t\n]\\|\\*+[^* \t\n]\\)\\)"
  "Regexp for one character of the content of a multi-line mark.
A line break counts only when the next line is neither blank nor a heading.")

(defun js/org-marks--regexp (mark &optional empty-ok)
  "Regexp for MARK, an entry of `js/org-marks'.
Group 1 is the opening delimiter, group 2 the content, and group 3 the
closing delimiter, which in a multi-line mark takes in a line break before
it.  The content has at least one character unless EMPTY-OK."
  (let* ((pl    (cdr mark))
         (multi (plist-get pl :multiline))
         (rep   (if empty-ok "*?" "+?")))
    (concat "\\(" (regexp-quote (plist-get pl :open)) "\\)"
            "\\(" (if multi (concat js/org-marks--multiline-char rep) (concat "." rep)) "\\)"
            "\\(" (if multi "\\(?:\n[ \t]*\\)?" "") (regexp-quote (plist-get pl :close)) "\\)")))

(defun js/org-marks--paragraph-bounds (pos)
  "Return (BEG . END) of the text around POS up to the blank lines or headings."
  (save-excursion
    (goto-char pos)
    (cons (if (re-search-backward "^[ \t]*$\\|^\\*+ " nil t) (point) (point-min))
          (progn (goto-char pos)
                 (if (re-search-forward "^[ \t]*$\\|^\\*+ " nil t) (match-beginning 0) (point-max))))))

;; In-buffer fontification with reveal-on-cursor: content carries the mark face; delimiters are hidden with =display ""= ONLY while point is outside the mark. While the cursor is inside (typing manually or in a yas field), the delimiters are shown, so the hiding never fights the live yas field overlay (the failure that broke snippet editing). Same idea as =org-appear= for emphasis markers.

(defvar-local js/org-marks--reveal-region nil
  "(BEG . END) whole-match bounds of the mark currently revealed.
`js/org-marks--display-spec' consults this so a mark's delimiters show
while the cursor is within it and hide otherwise.")

(defun js/org-marks--display-spec ()
  "Font-lock FACESPEC for a mark delimiter (group 1 or 3).
Hide it with =display \"\"= unless its mark (the whole match) is the one
under point, i.e. equals `js/org-marks--reveal-region'."
  (if (and js/org-marks--reveal-region
           (=  (match-beginning 0) (car js/org-marks--reveal-region))
           (=  (match-end 0)       (cdr js/org-marks--reveal-region)))
      '(face nil)
    '(face nil display "")))

(defun js/org-marks--keywords ()
  "Build font-lock keywords from `js/org-marks'.
The content has at least one character, so an empty mark shows its
delimiters; the delimiter display is point-aware via
`js/org-marks--display-spec'."
  (mapcar
   (lambda (mark)
     `(,(js/org-marks--regexp mark)
       (1 (js/org-marks--display-spec) prepend)
       (2 ',(plist-get (cdr mark) :face) prepend)
       (3 (js/org-marks--display-spec) prepend)))
   js/org-marks))

(defun js/org-marks--multiline-open-regexp ()
  "Regexp for the opening delimiter of any multi-line mark, or nil if there is none."
  (let ((opens (delq nil (mapcar (lambda (mark)
                                   (and (plist-get (cdr mark) :multiline)
                                        (plist-get (cdr mark) :open)))
                                 js/org-marks))))
    (and opens (regexp-opt opens))))

(defvar font-lock-beg)
(defvar font-lock-end)

(defun js/org-marks--extend-region ()
  "Extend the region font-lock is about to color over a whole multi-line mark.
Font-lock colors the changed lines only, and a multi-line mark matches only
from its opening delimiter.  When a multi-line mark opens earlier in the
paragraph of the region's start, the region starts at that line; when one
opens in the paragraph of the region's end, the region runs to that
paragraph's end.  Return non-nil when the region changed, as
`font-lock-extend-region-functions' requires."
  (let ((open (js/org-marks--multiline-open-regexp)) changed)
    (when open
      (save-excursion
        (save-match-data
          (let ((par-beg (car (js/org-marks--paragraph-bounds font-lock-beg))))
            (goto-char par-beg)
            (when (and (< par-beg font-lock-beg) (re-search-forward open font-lock-beg t))
              (goto-char (match-beginning 0))
              (setq font-lock-beg (line-beginning-position) changed t)))
          (let ((par (js/org-marks--paragraph-bounds font-lock-end)))
            (goto-char (max (car par) font-lock-beg))
            (when (and (> (cdr par) font-lock-end) (re-search-forward open font-lock-end t))
              (setq font-lock-end (cdr par) changed t))))))
    changed))

(defun js/org-marks--mark-at-point ()
  "Return (BEG . END) whole-match bounds of the mark containing point, else nil.
A single-line mark is looked for on the current line, and a multi-line mark
in the text around point up to the blank lines or headings."
  (let* ((p (point))
         (line (cons (line-beginning-position) (line-end-position)))
         par found)
    (save-excursion
      (save-match-data
        (dolist (mark js/org-marks)
          (unless found
            (let ((bounds (if (plist-get (cdr mark) :multiline)
                              (or par (setq par (js/org-marks--paragraph-bounds p)))
                            line))
                  (re (js/org-marks--regexp mark)))
              (goto-char (car bounds))
              (while (and (not found) (re-search-forward re (cdr bounds) t))
                (when (and (<= (match-beginning 0) p) (<= p (match-end 0)))
                  (setq found (cons (match-beginning 0) (match-end 0))))))))))
    found))

(defun js/org-marks-reveal ()
  "Reveal the mark under point and re-hide the previously revealed one.
On `post-command-hook' so cursor motion (not just edits) toggles delimiters."
  (let ((cur (js/org-marks--mark-at-point)))
    (unless (equal cur js/org-marks--reveal-region)
      (let ((old js/org-marks--reveal-region))
        (setq js/org-marks--reveal-region cur)
        (when old (font-lock-flush (car old) (cdr old)))
        (when cur (font-lock-flush (car cur) (cdr cur)))))))

(defun js/org-marks-setup ()
  "Install custom inline-mark fontification + reveal-on-cursor in this buffer."
  (let ((kw (js/org-marks--keywords)))
    (font-lock-remove-keywords nil kw)
    (font-lock-add-keywords nil kw 'append))
  ;; A mark over several lines: font-lock records each such match
  ;; (`font-lock-multiline'), so an edit inside it colors the whole mark
  ;; again, and the region to color is extended to the mark's first line.
  ;; `font-lock-extend-region-functions' is a plain list that font-lock
  ;; calls element by element, so a buffer-local `add-hook' (which adds
  ;; the symbol t) would break it.
  (setq-local font-lock-multiline t)
  (unless (memq #'js/org-marks--extend-region font-lock-extend-region-functions)
    (setq-local font-lock-extend-region-functions
                (append font-lock-extend-region-functions (list #'js/org-marks--extend-region))))
  (add-hook 'post-command-hook #'js/org-marks-reveal nil t)
  (when font-lock-mode (font-lock-flush)))

;; A guide that opens with an id link: the guide text under the linked heading is drawn below the link as the after-string of an overlay, so the buffer and the file hold only the link. The text is read from the file on disk and read again only after that file has changed. It is drawn when the buffer is opened, when font-lock colors a typed link, and after a save or a revert.

(defvar js/org-guide-link--cache (make-hash-table :test 'equal)
  "Heading ID -> (FILE MTIME TEXT): guide text read from the file that holds the heading.")

(defconst js/org-guide-link--regexp
  "<o{[ \t]*\\(\\[\\[id:\\([^]:\n]+\\)\\]\\(?:\\[[^]\n]*\\]\\)?\\]\\)"
  "A guide mark that opens with an id link.
Group 1 is the link, and group 2 is the ID of the heading that holds the guide text.")

(defun js/org-guide-link--read (id file)
  "Return the guide text under the heading ID of FILE, read from disk, or nil."
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (when (re-search-forward (concat "^[ \t]*:ID:[ \t]+" (regexp-quote id) "[ \t]*$") nil t)
      (let ((end (save-excursion
                   (if (re-search-forward "^\\*+ " nil t) (match-beginning 0) (point-max))))
            (re (js/org-marks--regexp (assq 'guide js/org-marks)))
            parts)
        (while (re-search-forward re end t)
          (push (string-trim (match-string 2)) parts))
        (and parts (string-join (nreverse parts) "\n"))))))

(defun js/org-guide-link--text (id)
  "Return the guide text kept under the heading ID, or a notice in brackets.
The file that holds the heading is read again only after it has changed."
  (require 'org-id)
  (let* ((found (org-id-find-id-file id))
         (file (and found (expand-file-name found))))
    (if (not (and file (file-readable-p file)))
        (format "[guide link: no file holds a heading with the ID %s]" id)
      (let ((mtime (file-attribute-modification-time (file-attributes file)))
            (hit (gethash id js/org-guide-link--cache)))
        (if (and hit (equal (car hit) file) (time-equal-p (nth 1 hit) mtime))
            (nth 2 hit)
          (let ((text (or (js/org-guide-link--read id file)
                          (format "[guide link: %s holds no guide under a heading with the ID %s]"
                                  (file-name-nondirectory file) id))))
            (puthash id (list file mtime text) js/org-guide-link--cache)
            text))))))

(defun js/org-guide-link--place ()
  "Draw the linked guide text under the guide link just matched.
Called with the match data of `js/org-guide-link--regexp'.  The text is the
after-string of an overlay on the link, so the buffer text and the file stay
as typed.  A link in a code block or in verbatim text gets none.  Return
nil, so that font-lock adds no face."
  (let ((start (match-beginning 0))
        (beg (match-beginning 1))
        (end (match-end 1))
        (id (match-string-no-properties 2)))
    (save-match-data
      (remove-overlays beg end 'js/org-guide-link t)
      (unless (js/org-marks--protected-p start)
        (let ((ov (make-overlay beg end nil t nil))
              ;; Text of the report's own after the link starts on a new line.
              (tail (save-excursion
                      (goto-char end)
                      (if (looking-at-p "[ \t]*\\(?:\n[ \t]*\\)?}o>") "" "\n"))))
          (overlay-put ov 'js/org-guide-link t)
          (overlay-put ov 'evaporate t)
          (overlay-put ov 'after-string
                       (propertize (concat "\n" (js/org-guide-link--text id) tail)
                                   'face 'js/org-mark-guide-face)))))
    nil))

(defun js/org-guide-links-refresh ()
  "Draw the linked guide text under each guide link of the current buffer."
  (when (derived-mode-p 'org-mode)
    (org-with-wide-buffer
     (remove-overlays (point-min) (point-max) 'js/org-guide-link t)
     (goto-char (point-min))
     (while (re-search-forward js/org-guide-link--regexp nil t)
       (js/org-guide-link--place)))))

(defun js/org-guide-links-after-file-change ()
  "After a save or a revert, draw again the linked guide text that may have changed.
That is the text under the guide links of this buffer and of its indirect
buffers.  When this file holds guide text that a buffer shows, it is the
text in every org buffer."
  (when (derived-mode-p 'org-mode)
    (let* ((base (or (buffer-base-buffer) (current-buffer)))
           (file (buffer-file-name base))
           (source (and file
                        (catch 'source
                          (maphash (lambda (_id hit)
                                     (when (file-equal-p (car hit) file) (throw 'source t)))
                                   js/org-guide-link--cache)
                          nil))))
      (dolist (buf (buffer-list))
        (when (or source (eq (or (buffer-base-buffer buf) buf) base))
          (with-current-buffer buf (js/org-guide-links-refresh)))))))

(defun js/org-guide-links-setup ()
  "Show linked guide text in this org buffer, now and as a guide link is typed."
  (let ((kw `((,js/org-guide-link--regexp (0 (js/org-guide-link--place))))))
    (font-lock-remove-keywords nil kw)
    (font-lock-add-keywords nil kw 'append))
  (js/org-guide-links-refresh))

(add-hook 'org-mode-hook #'js/org-guide-links-setup)
(add-hook 'after-save-hook #'js/org-guide-links-after-file-change)
(add-hook 'after-revert-hook #'js/org-guide-links-after-file-change)

;; Export helpers: escape content per backend, wrap it.

(defun js/org-marks--latex-escape (s)
  "Escape LaTeX special characters in S in a single pass.
Org does not escape the content of an @@latex:...@@ export snippet, so we
must protect it ourselves before wrapping it in a LaTeX command."
  (replace-regexp-in-string
   "[\\{}$&#%_^~]"
   (lambda (m)
     (pcase m
       ("\\" "\\textbackslash{}") ("{" "\\{") ("}" "\\}")
       ("$" "\\$") ("&" "\\&") ("#" "\\#") ("%" "\\%") ("_" "\\_")
       ("^" "\\textasciicircum{}") ("~" "\\textasciitilde{}")))
   s t t))

(defun js/org-marks--latex-hl (rgb content &optional fg-rgb)
  "Return an @@latex@@ colorbox of CONTENT in background RGB, optional FG-RGB text."
  (let ((body (js/org-marks--latex-escape content)))
    (format "@@latex:\\colorbox[rgb]{%s}{%s}@@"
            rgb
            (if fg-rgb (format "\\textcolor[rgb]{%s}{%s}" fg-rgb body) body))))

(defun js/org-marks--html-hl (bg content &optional fg)
  "Return an @@html@@ span of CONTENT with background BG, optional color FG."
  (format "@@html:<span style=\"background-color:%s%s\">%s</span>@@"
          bg (if fg (format ";color:%s" fg) "")
          (org-html-encode-plain-text content)))

;; The per-mark export functions referenced by the registry.

(defun js/org-mark-export-comment (content backend)
  "Export a comment mark: a visible margin note in LaTeX/HTML, bracketed elsewhere."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (format "@@latex:\\todo{%s}@@" (js/org-marks--latex-escape content)))
   ((org-export-derived-backend-p backend 'html)
    (format "@@html:<span style=\"color:#d35400;font-style:italic\">[%s]</span>@@"
            (org-html-encode-plain-text content)))
   (t (format "[NOTE: %s]" content))))

(defun js/org-mark-export-hl-red (content backend)
  "Export the red highlight mark."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (js/org-marks--latex-hl "0.70,0.13,0.13" content "1,1,1"))
   ((org-export-derived-backend-p backend 'html)
    (js/org-marks--html-hl "#b22222" content "#ffffff"))
   (t content)))

(defun js/org-mark-export-hl-yellow (content backend)
  "Export the yellow highlight mark."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (js/org-marks--latex-hl "1,0.95,0.46" content))
   ((org-export-derived-backend-p backend 'html)
    (js/org-marks--html-hl "#fff176" content))
   (t content)))

(defun js/org-mark-export-hl-green (content backend)
  "Export the green highlight mark."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (js/org-marks--latex-hl "0.68,0.84,0.50" content))
   ((org-export-derived-backend-p backend 'html)
    (js/org-marks--html-hl "#aed581" content))
   (t content)))

(defun js/org-mark-export-strong (content backend)
  "Export the strong / loud highlight (bright fill)."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (js/org-marks--latex-hl "1,0.835,0.31" content "0,0,0"))
   ((org-export-derived-backend-p backend 'html)
    (js/org-marks--html-hl "#ffd54f" content "#000000"))
   (t content)))

(defun js/org-mark-export-strike (content backend)
  "Export the strike mark (cut / delete / done)."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (format "@@latex:\\sout{%s}@@" (js/org-marks--latex-escape content)))
   ((org-export-derived-backend-p backend 'html)
    (format "@@html:<s>%s</s>@@" (org-html-encode-plain-text content)))
   (t content)))

(defun js/org-mark-export-key (content backend)
  "Export the key / emphasis mark (bold colored ink)."
  (cond
   ((org-export-derived-backend-p backend 'latex)
    (format "@@latex:\\textbf{\\textcolor[rgb]{0.38,0.686,0.937}{%s}}@@"
            (js/org-marks--latex-escape content)))
   ((org-export-derived-backend-p backend 'html)
    (format "@@html:<strong style=\"color:#61afef\">%s</strong>@@"
            (org-html-encode-plain-text content)))
   (t content)))

(defun js/org-mark-export-guide (_content _backend)
  "Export a guide mark: nothing, on every backend."
  "")

;; The export hook: rewrite marks to backend output before Org parses, skipping src/example/verbatim contexts and trimming the captured text.

(defun js/org-marks--protected-p (pos)
  "Non-nil if POS is in an Org context where marks must not be rewritten."
  (save-excursion
    (goto-char pos)
    (or (memq (org-element-type (org-element-at-point))
              '(src-block example-block export-block fixed-width
                comment comment-block latex-environment keyword))
        (memq (org-element-type (org-element-context))
              '(code verbatim)))))

(defun js/org-marks-preprocess (backend)
  "Rewrite custom inline marks to BACKEND output before Org parses the buffer."
  (org-with-wide-buffer
   (dolist (mark js/org-marks)
     (let* ((pl  (cdr mark))
            (efn (plist-get pl :export))
            (re  (js/org-marks--regexp mark t)))
       (goto-char (point-min))
       (while (re-search-forward re nil t)
         ;; Capture span + content BEFORE calling protected-p / the export
         ;; function -- both run `org-element'/regexp code that clobbers the
         ;; match data, so replace-match would rewrite the wrong region.
         (let* ((mbeg    (match-beginning 0))
                (mend    (match-end 0))
                (content (string-trim (match-string 2))))
           (if (js/org-marks--protected-p mbeg)
               (goto-char mend)
             (let ((rep (funcall efn content backend)))
               (delete-region mbeg mend)
               (goto-char mbeg)
               (insert rep)))))))))

;; Wire it up, migrate off the old hardcoded highlight functions, and add =todonotes= to the LaTeX preamble for the comment mark's margin notes.

(remove-hook 'org-mode-hook #'org-add-persistent-highlights)
(remove-hook 'org-mode-hook #'org-hide-markers-without-space)

(add-hook 'org-mode-hook #'js/org-marks-setup)
(add-hook 'org-export-before-processing-functions #'js/org-marks-preprocess)

(with-eval-after-load 'ox-latex
  (add-to-list 'org-latex-packages-alist '("" "todonotes" nil) t))

;; Org always tangles a final newline, but the inline-mark snippets must end
;; exactly at the body or expansion inserts a stray line break on field exit.
;; Strip the trailing newline from these snippet files after every tangle.
(defun js/org-marks-strip-yas-newline ()
  "Strip trailing newlines from a freshly tangled inline-mark snippet file."
  (when (and buffer-file-name
             (string-match-p "/public_yasnippets/org-mode/org\\.\\(h[a-z]\\|note\\)\\'"
                             buffer-file-name))
    (goto-char (point-max))
    (skip-chars-backward "\n")
    (when (< (point) (point-max))
      (delete-region (point) (point-max))
      (save-buffer))))

(add-hook 'org-babel-post-tangle-hook #'js/org-marks-strip-yas-newline)

;; Imposing a mark on existing text: the yas keys insert a fresh mark as you type, but to wrap text you have ALREADY written, select it and use =js/org-mark-region= (reads the type) or the =HH= key-chord transient (one key per type). Both wrap the active region in the chosen mark's delimiters using the same registry; with no region they insert an empty mark, point inside. The region is captured before the transient opens, so transient's own keymap can't lose it.

(require 'transient)
(require 'key-chord)

(defvar js/org-mark--region nil
  "(BEG . END) captured when the mark transient opens; consumed by the next apply.")

(defun js/org-mark-apply (type)
  "Wrap the region in inline mark TYPE, or insert an empty TYPE mark at point.
Prefers the region captured by `js/org-mark-dispatch', else the live region."
  (let* ((pl    (cdr (assq type js/org-marks)))
         (open  (plist-get pl :open))
         (close (plist-get pl :close))
         (reg   (or js/org-mark--region
                    (and (use-region-p) (cons (region-beginning) (region-end))))))
    (setq js/org-mark--region nil)
    (if reg
        (let ((beg (car reg)) (end (cdr reg)))
          (goto-char end) (insert close)
          (goto-char beg) (insert open)
          (goto-char (+ end (length open) (length close))))
      (insert open close)
      (backward-char (length close)))))

(defun js/org-mark-region (type)
  "Impose inline mark TYPE on the region (or insert an empty one).  Reads TYPE."
  (interactive
   (list (intern (completing-read
                  "Mark: " (mapcar (lambda (m) (symbol-name (car m))) js/org-marks) nil t))))
  (js/org-mark-apply type))

(transient-define-prefix js/org-mark-transient ()
  "Impose an inline mark on the region (or insert one)."
  [["Highlight"
    ("r" "red"    (lambda () (interactive) (js/org-mark-apply 'hl-red)))
    ("y" "yellow" (lambda () (interactive) (js/org-mark-apply 'hl-yellow)))
    ("g" "green"  (lambda () (interactive) (js/org-mark-apply 'hl-green)))]
   ["Other"
    ("i" "strong" (lambda () (interactive) (js/org-mark-apply 'strong)))
    ("x" "strike" (lambda () (interactive) (js/org-mark-apply 'strike)))
    ("b" "key"    (lambda () (interactive) (js/org-mark-apply 'key)))
    ("c" "note"   (lambda () (interactive) (js/org-mark-apply 'comment)))
    ("o" "guide"  (lambda () (interactive) (js/org-mark-apply 'guide)))]])

(defun js/org-mark-dispatch ()
  "Capture the active region (if any) and open the inline-mark transient."
  (interactive)
  (setq js/org-mark--region (and (use-region-p)
                                 (cons (region-beginning) (region-end))))
  (js/org-mark-transient))

;; Bound as a key-chord (HH) rather than C-c m, which a minor-mode map shadowed.
;; require here because this block tangles before the key-chord package setup.
(with-eval-after-load 'org
  (key-chord-define org-mode-map "HH" #'js/org-mark-dispatch))

(defun js/org-mark-note ()
  "Wrap the region in a note mark, or insert an empty one with point inside."
  (interactive)
  (js/org-mark-apply 'comment))

(with-eval-after-load 'org
  (key-chord-define org-mode-map "NN" #'js/org-mark-note))
;; Critique word counts

;; =js/critique-wc-mode= shows a live word count at the right edge of the headings in a grant critique draft, the org files named =*_critique.org= or =*critique-draft.org= that the [[file:~/.claude/skills/grantreview-mod/SKILL.md][grantreview-mod]] skill makes. A criterion heading such as =* Impact (scored, 250 words)= shows the sum of the text under its Strengths, Weaknesses, and Evaluation subheadings against the limit in its title, in the error face when over. Lines that start with =#= are notes and are not counted. The counts are overlays, so they are never saved or copied, and they redraw two seconds after typing stops.

;; #+name: critique-word-counts

(defface js/critique-wc-face '((t :inherit shadow))
  "Face for a word count beside a critique heading.")
(defface js/critique-wc-over-face '((t :inherit error))
  "Face for a word count that exceeds its criterion's limit.")

(defun js/critique-wc--words (beg end)
  "Count words between BEG and END, skipping note lines that start with #."
  (let ((n 0))
    (save-excursion
      (goto-char beg)
      (while (< (point) end)
        (unless (looking-at-p "[ \t]*#\\(?: \\|$\\)")
          (setq n (+ n (count-words (line-beginning-position)
                                    (min end (line-end-position))))))
        (forward-line 1)))
    n))

(defun js/critique-wc--show (pos text face)
  "Draw TEXT in FACE at the right edge of the line at POS."
  (let ((ov (make-overlay pos pos)))
    (overlay-put ov 'js/critique-wc t)
    (overlay-put ov 'after-string
                 (concat (propertize " " 'display
                                     `(space :align-to (- right ,(1+ (length text)))))
                         (propertize text 'face face)))))

(defun js/critique-wc-update ()
  "Redraw the word counts in the current critique buffer.
A criterion heading has a title ending in \"(scored, 500 words)\".  Its count
is the sum of the text under its Strengths, Weaknesses, and Evaluation
subheadings."
  (interactive)
  (remove-overlays (point-min) (point-max) 'js/critique-wc t)
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (let ((case-fold-search nil) crit-eol limit total)
        (cl-flet ((flush ()
                    (when crit-eol
                      (js/critique-wc--show
                       crit-eol (format "%d / %d" total limit)
                       (if (> total limit) 'js/critique-wc-over-face 'js/critique-wc-face)))))
          (while (re-search-forward "^\\(\\*+\\) \\(.*\\)$" nil t)
            (let ((level (length (match-string 1)))
                  (title (match-string 2))
                  (eol (line-end-position)))
              (cond
               ((= level 1)
                (flush)
                (if (string-match "(\\(?:un\\)?scored, \\([0-9]+\\) words)" title)
                    (setq crit-eol eol total 0
                          limit (string-to-number (match-string 1 title)))
                  (setq crit-eol nil)))
               ((and crit-eol (= level 2)
                     (member title '("Strengths" "Strength" "Weaknesses" "Weakness" "Evaluation")))
                (let* ((end (save-excursion
                              (if (re-search-forward "^\\*+ " nil t)
                                  (line-beginning-position) (point-max))))
                       (n (js/critique-wc--words (1+ eol) end)))
                  (setq total (+ total n)))))))
          (flush))))))

(defvar-local js/critique-wc--timer nil)

(define-minor-mode js/critique-wc-mode
  "Show live word counts beside the headings of a grant critique draft."
  :lighter " cWC"
  (when js/critique-wc--timer (cancel-timer js/critique-wc--timer))
  (setq js/critique-wc--timer nil)
  (if js/critique-wc-mode
      (let ((buf (current-buffer)))
        (js/critique-wc-update)
        (setq js/critique-wc--timer
              (run-with-idle-timer
               2 t (lambda ()
                     (when (and (buffer-live-p buf) (eq buf (current-buffer)))
                       (js/critique-wc-update))))))
    (remove-overlays (point-min) (point-max) 'js/critique-wc t)))

(defun js/critique-wc-maybe ()
  "Turn the word counts on in files named *_critique.org or *critique-draft.org."
  (when (and buffer-file-name
             (string-match-p "\\(?:_critique\\|critique-draft\\)\\.org\\'" buffer-file-name))
    (js/critique-wc-mode 1)))

(add-hook 'org-mode-hook #'js/critique-wc-maybe)
;; Tags

        (setq
         org-tags-exclude-from-inheritance
         (list
	  "alert"
          "biotool"
          "biopipe"
          "bimonthly"
          "block"
          "blk"
          "flat"
          "hierarchy"
          "include"
          "semimonthly"
          "purpose"
          "midGoal"
          "nearGoal"
          "focus"
          "project"
          "daily"
          "dinner"
	  "kit"
          "maint"
          "manuscript"
          "mod"
          "monthly"
	  "poster"
          "present"
          "prog"
          "report"
          "routine"
          "soln"
          "weekly"
          "write"
          "sci_rep"
          "stretch"
          "study"))
;; .TODO

;; org-todo-keyword-faces moved to work.org agenda coloring block

;; keep TODO state timestamps in drawer
(setq org-log-into-drawer t)

;; add done timestamp
(setq org-log-done 'time)

;; enforce dependencies
(setq org-enforce-todo-dependencies t)

;; priority levels
(setq org-highest-priority 65)
(setq org-lowest-priority 89)
(setq org-default-priority 89)

;; org-schedule, org-deadline and org-todo act on the heading at point only,
;; even when a region is active (Org's default applies them to every heading in it)
(setq org-loop-over-headlines-in-active-region nil)
;; open in same frame

(setq org-link-frame-setup
      '((vm . vm-visit-folder)
        (vm-imap . vm-visit-imap-folder)
        (gnus . org-gnus-no-new-news)
        (file . find-file)  ;; Open files in the same frame
        (wl . wl)))
;; Set org-file-apps to use xdg-open for all file extensions

;; A file link to a PDF that ends in =::N= opens the PDF at page N in okular. Usage: =[[file:~/library/lopez2015foodlab.pdf::897][page 897]]=. N is the PDF's page index, not the number printed on the page. A PDF link without =::N= opens with xdg-open. Org replaces =%1= with the page captured by the entry's regexp group and =%s= with the shell-quoted file path, so the command needs no quotes around =%s=. A link to an HTML file opens in a new Brave window; C-u C-c C-o does the same (see "Open URLs in new window with C-u C-c C-o").

(setq org-file-apps
      `((directory . "/usr/bin/gnome-terminal --working-directory=\"%s\"")
        ("\\.x?html?\\'" . "setsid -w brave-browser --new-window %s")
        ("\\.pdf::\\([0-9]+\\)\\'" . "setsid -w okular -p %1 %s")
        ("\\.pdf\\'" . "setsid -w xdg-open \"%s\"")
        ("\\.pptx\\'" . "setsid -w xdg-open \"%s\"")
        ("\\.svg\\'" . "setsid -w xdg-open \"%s\"")
        ("\\.xlsx\\'" . "setsid -w xdg-open \"%s\"")
        ("\\.org\\'" . emacs)
        ("\\.sty\\'" . emacs)
        ("\\.sh\\'" . emacs)
        ("\\.smk\\'" . emacs)
        ("\\.tex\\'" . emacs)
        ("\\.json\\'" . emacs)
        ("\\.\\(yaml\\|yml\\|txt\\|md\\|conf\\|list\\|tex\\)\\'" .
         (lambda (file path)
           (start-process "emacsclient" nil
                          "setsid"
                          "/usr/local/bin/emacsclient"
                          "--socket-name" "/home/jeszyman/.emacs.d/server/server"
                          "-c" (expand-file-name file))))
        (t . "setsid -w xdg-open \"%s\"")))
;; okular: insert a link to the page shown in okular

;; =C-c C-l=, then =okular= at the link prompt, inserts a file link to the PDF and page shown in okular, with the text =page N= offered as its description. When more than one okular window shows a document, it asks which file. Okular reports its file and page over D-Bus, and the link it builds opens through the PDF page entry in =org-file-apps= above. No link of type =okular:= is written; the name exists only as a choice at the link prompt.

(defun js/okular-views ()
  "Return (FILE . PAGE) for each okular window that shows a document."
  (require 'dbus)
  (delq nil
        (mapcar (lambda (svc)
                  (ignore-errors
                    (let ((file (dbus-call-method :session svc "/okular" "org.kde.okular" "currentDocument")))
                      (unless (string-empty-p file)
                        (cons (abbreviate-file-name file)
                              (dbus-call-method :session svc "/okular" "org.kde.okular" "currentPage"))))))
                (seq-filter (lambda (s) (string-match-p "\\`org\\.kde\\.okular\\(-[0-9]+\\)?\\'" s))
                            (dbus-list-names :session)))))

(defun js/org-okular-page-link-complete (&optional _arg)
  "Return a file link to the page shown in okular, asking which window when there are several."
  (let* ((views (js/okular-views))
         (file (cond ((null views) (user-error "No okular window shows a document"))
                     ((cdr views) (completing-read "Okular window: " views nil t))
                     (t (caar views)))))
    (format "file:%s::%d" file (cdr (assoc file views)))))

(org-link-set-parameters "okular" :complete #'js/org-okular-page-link-complete)

(org-link-set-parameters
 "file"
 :insert-description (lambda (link _desc)
                       (when (string-match "\\.pdf::\\([0-9]+\\)\\'" link)
                         (format "page %s" (match-string 1 link)))))
;; ssh: link type

;; Opens a gnome-terminal SSH session. Usage: =[[ssh:jeff-beast][label]]=

(org-link-set-parameters "ssh"
  :follow (lambda (path)
    (start-process "gnome-terminal-ssh" nil
                   "/usr/bin/gnome-terminal" "--" "ssh" path)))
;; Lists

(setq org-cycle-include-plain-lists 'integrate)
(setq org-list-indent-offset 0)
;; Inline images

(setq org-display-inline-images t
      org-startup-with-inline-images t)
;; Tables

;; https://emacs.stackexchange.com/questions/22210/auto-update-org-tables-before-each-export
;; broke tangle?
;; (add-hook 'before-save-hook 'org-table-recalculate-buffer-tables)
(setq org-startup-align-all-tables t)
(setq org-startup-shrink-all-tables t)
;; org-image-actual-width
;; When set as a list as below, 300 pixels will be the default, but another width can be specified through ATTR, e.g. #+ATTR_ORG: :width 800px

(setq org-image-actual-width '(300))
;; Reload inline images after code eval

(add-hook 'org-babel-after-execute-hook #'org-redisplay-inline-images)
;; LaTeX preview

(setq org-format-latex-options (plist-put org-format-latex-options :scale 3))
;; Show macro values in the buffer
;; Each ={{{macro}}}= call is displayed as its expansion, computed by Org's own =org-macro-expand=; the file text is unchanged and export is unaffected. A changed =#+MACRO:= definition shows after =M-x org-mode-restart=. Adapted from [[https://notes.alexkehayias.com/emacs-inline-macro-in-the-buffer/][Alex Kehayias, Org-Mode Inline Macro in the Buffer]], with the match widened so calls with decimals or several arguments (={{{pct(525,0.3)}}}=) also display.
;; #+name: org-macro-inline-display

(add-to-list 'font-lock-extra-managed-props 'display)
(font-lock-add-keywords
 'org-mode
 '(("\\({{{[^}\n]+}}}\\)" 0
    `(face nil display
           ,(format "%s"
                    (let* ((input-str (match-string 0))
                           (el (with-temp-buffer
                                 (insert input-str)
                                 (goto-char (point-min))
                                 (org-element-context)))
                           (text (org-macro-expand el org-macro-templates)))
                      (if text text input-str)))))))
;; Source code and tangle

;; Stale =.elc= files silently override =.el= source — Emacs's =load= prefers byte-compiled files. After tangling new code into a =.el= file, delete any corresponding =.elc= or recompile. The =public_config.elc= incident (2026-03-18) caused org MCP tools to silently not register for months because the =.elc= predated the registration code.

; For org 9.7
(setq org-babel-tangle-remove-file-before-write 'auto)
;; Default header arguments
;; #+name: babel_default_header_args

(setq org-babel-default-header-args '(
				      (:comments . "no")
				      (:mkdirp . "yes")
				      (:padline . "no")
				      (:results . "silent")
                                      (:cache . "no")
                                      (:eval . "never-export")
                                      (:exports . "none")
                                      (:noweb . "yes")
                                      (:tangle . "no")
                                      (:tangle-mode . #o755)
				      ))
;; General

(setq
 ;; Blocks inserted directly without additional formatting
 org-babel-inline-result-wrap "%s"
 ;;
 ;; Preserve language-specific indentation, aligns left
 org-src-preserve-indentation t
 ;;
 ;; Tab works like in major mode of lanuauge
 org-src-tab-acts-natively t
 ;;
 org-edit-src-content-indentation 0
 ;;
 org-babel-python-command "python3"
 ;;
 org-confirm-babel-evaluate nil
 ;;
 org-src-fontify-natively t
 ;;
 ;; Open src windows in current frames
 org-src-window-setup 'current-window)
;; disable confrmation for elisp execution of org src blocks
(setq safe-local-variable-values '((org-confirm-elisp-link-function . nil)))

(setq org-hide-block-startup t)
;; Toggle collapse blocks

(defvar org-blocks-hidden nil)

(defun org-toggle-blocks ()
  (interactive)
  (if org-blocks-hidden
      (org-show-block-all)
    (org-hide-block-all))
  (setq-local org-blocks-hidden (not org-blocks-hidden)))
;; org-babel-min-lines-for-block-output
;; When executing a source block in org mode with the output set to verbatim, it will sometimes wrap the results in an #begin_example block, and sometimes it uses : symbols at the beginning of the line. Prevented with org-babel-src-preserve-indentation

;; https://emacs.stackexchange.com/questions/39390/force-org-to-use-instead-of-begin-example-for-source-block-output

(setq org-babel-min-lines-for-block-output 1000)
;; Change noweb wrapper symbols

(setq org-babel-noweb-wrap-start "<#"
      org-babel-noweb-wrap-end "#>")
;; Strip properties drawers from tangled output

(defun js/strip-properties-from-tangle ()
  "Remove tangled :PROPERTIES: drawer comments and collapse excess blank lines."
  (save-excursion
    (goto-char (point-min))
    (while (re-search-forward "^;; :PROPERTIES:\n\\(;; .*\n\\)*;; :END:\n" nil t)
      (replace-match ""))
    (goto-char (point-min))
    (while (re-search-forward "\n\\{3,\\}" nil t)
      (replace-match "\n\n")))
  (save-buffer))

(add-hook 'org-babel-post-tangle-hook #'js/strip-properties-from-tangle)
;; Distinguish Org Edit Special buffers

;; Distinguish Org Edit Special buffers
;;
;; When using `org-edit-special` (C-c '), Org opens the code block
;; in a temporary buffer running `org-src-mode`. By default, this
;; buffer looks almost identical to the main Org buffer, making it
;; hard to tell which context you're in.
;;
;; To fix that, we remap the `default` face inside `org-src-mode`
;; to use a darker tinted background (e.g. "#0d1b2a"). This way,
;; it's visually obvious when you're editing inside the special
;; buffer versus just looking at the block in the Org file.
;;
;; The change is buffer-local and disappears automatically when you
;; exit the special edit view.

(defun my/org-src-buffer-setup ()
  "Change background for org-src buffers to indicate special edit view."
  (face-remap-add-relative 'default '(:background "#1b1f2d"))) ; pick your color

(add-hook 'org-src-mode-hook #'my/org-src-buffer-setup)
;; Header views and cycling

(setq org-show-hierarchy-above t)

(setq org-fold-show-context-detail
      '((default . tree)))
(setq
 org-show-context-detail
 '((agenda . ancestors)
   (bookmark-jump . ancestors)
   (isearch . ancestors)
   (default . ancestors))
)
(defun org-hide-all-src-blocks ()
  "Hide all source blocks in the current Org buffer."
  (interactive)
  (org-babel-map-src-blocks nil
    (save-excursion
      (goto-char (org-babel-where-is-src-block-head))
      (org-hide-block-toggle t))))

(defun my-collapse-all-drawers (&optional arg)
  "Hide all drawers and optionally cycle global visibility.
When called with a prefix ARG (C-u), also cycle global visibility, hide all src blocks, and jump to the beginning of the buffer."
  (interactive "P")
  (org-hide-drawer-all)
  (when arg
    (org-cycle-global)
    (org-hide-all-src-blocks)
    (goto-char (point-min))) ;; Use `goto-char` instead of `beginning-of-buffer` for clarity
  ;; Ensure tags are aligned after all visibility changes
  (org-align-tags t)) ;; Pass `t` to align all tags in the buffer

(global-set-key (kbd "C-c d") 'my-collapse-all-drawers)
;; You might want to remove the hook if you don't want this function to run every time you open an org file
(add-hook 'org-mode-hook 'my-collapse-all-drawers)

(defun my-hide-drawers-after-agenda-goto ()
  "Collapse drawers after agenda navigation."
  (org-hide-drawer-all))
(add-hook 'org-agenda-after-show-hook #'my-hide-drawers-after-agenda-goto)
;; No blank lines!

(setq org-cycle-separator-lines 0)
(setq yas-indent-line 'fixed)

;; https://chatgpt.com/c/670d4cb7-5c08-8005-bec8-a2800e4bd0c4

;; (defun my-remove-trailing-newlines-in-tangled-blocks ()
;;   "Remove trailing newlines from tangled block bodies."
;;   (save-excursion
;;     (goto-char (point-max))
;;     (when (looking-back "\n" nil)
;;       (delete-char -1))))

;; (add-hook 'org-babel-post-tangle-hook #'my-remove-trailing-newlines-in-tangled-blocks)
;; General

(setq org-confirm-shell-link-function nil)
(with-eval-after-load 'org
        (add-to-list 'org-modules 'org-habit))

;; Clock times in hours and minutes
;;  (see https://stackoverflow.com/questions/22720526/set-clock-table-duration-format-for-emacs-org-mode
(setq org-time-clocksum-format
      '(:hours "%d" :require-hours t :minutes ":%02d" :require-minutes t))
(setq org-duration-format (quote h:mm))

(setq org-catch-invisible-edits 'error)
(global-set-key (kbd "C-c l") 'org-store-link)
(setq org-indirect-buffer-display 'current-window)

(setq org-id-link-to-org-use-id 'use-existing)
;;https://stackoverflow.com/questions/28351465/emacs-orgmode-do-not-insert-line-between-headers

;; Unchecked checkboxes never block a done state.
(customize-set-variable 'org-enforce-todo-checkbox-dependencies nil)
;; don't adapt indentation to header level
(setq org-adapt-indentation nil)

(setq org-support-shift-select t)
(setq org-src-window-setup 'current-window)
(setq org-export-async-debug nil)
;; ensures that any file with the .org extension will automatically open in org-mode
(add-to-list 'auto-mode-alist '("\\.org\\'" . org-mode))
;; Make heading regex include tags
(setq org-heading-regexp "^[[:space:]]*\\(\\*+\\)\\(?: +\\(.*?\\)\\)?[ \t]*\\(:[[:alnum:]_@#%:]+:\\)?[ \t]*$")
;; org-blank-before-new-entry
;; https://stackoverflow.com/questions/28351465/emacs-orgmode-do-not-insert-line-between-headers

(setq org-blank-before-new-entry '((heading . nil) (plain-list-item . nil)))
;; my-org-tree-to-indirect-buffer

(defun my-org-tree-to-indirect-buffer (&optional arg)
  "Open current org tree in indirect buffer, using one prefix argument.
When called with two prefix arguments, ARG, run the original function without prefix argument."
  (interactive "P")
  (if (equal arg '(16)) ; 'C-u C-u' produces (16)
      (org-tree-to-indirect-buffer nil) ; original behavior
    (org-tree-to-indirect-buffer t)) ; one prefix argument
  ;; Defer drawer collapse: org-tree-to-indirect-buffer calls org-show-entry
  ;; internally, which re-opens drawers after the buffer is created. Running
  ;; after the current command cycle ensures we collapse last.
  (run-with-idle-timer 0 nil #'my-collapse-all-drawers))
(define-key org-mode-map (kbd "C-c C-x b") 'my-org-tree-to-indirect-buffer)
;; my/org-subtree-view-up

(defun my/org-subtree-view-up ()
  "Change this window's subtree view to the subtree one level up.
The parent is shown as an outline with the cursor on the heading just left."
  (interactive)
  (unless (and (derived-mode-p 'org-mode)
               (or (buffer-narrowed-p) (buffer-base-buffer)))
    (user-error "This window is not showing a subtree view"))
  (let* ((child (point-min))
         (parent (save-excursion
                   (save-restriction
                     ;; The parent lies outside the narrowed region.
                     (widen)
                     (goto-char child)
                     (org-back-to-heading t)
                     (and (org-up-heading-safe) (point))))))
    (unless parent (user-error "Already at a top-level heading"))
    (widen)
    (goto-char parent)
    (org-narrow-to-subtree)
    (org-fold-hide-subtree)
    (org-fold-show-entry t)
    (org-fold-show-children)
    ;; Name the view as `org-tree-to-indirect-buffer' does: FILE::HEADING.
    (when (buffer-base-buffer)
      (rename-buffer (format "%s::%s" (buffer-name (buffer-base-buffer))
                             (org-get-heading 'no-tags))
                     t))
    (goto-char child)
    (set-window-start nil (point-min) t)))
(define-key org-mode-map (kbd "C-c C-x ^") 'my/org-subtree-view-up)
;; Export
;; #+name: orgmode_export_general

;; the below as nil fucks of export of inline code
(setq org-export-babel-evaluate t)
;; https://emacs.stackexchange.com/questions/23982/cleanup-org-mode-export-intermediary-file/24000#24000

(with-eval-after-load 'org
  (setq org-export-backends '(ascii html latex beamer odt icalendar md org))
  (require 'ox-beamer))

(setq-default cache-long-scans nil)
(setq org-export-with-broken-links t)
(setq org-export-allow-bind-keywords t)

(setq org-export-with-sub-superscripts nil
      org-export-headline-levels 2
      org-export-with-toc nil
      org-export-with-section-numbers nil
      org-export-with-tags nil
      org-export-with-todo-keywords nil)
(setq org-odt-preferred-output-format "docx")
;; Open URLs in new window with C-u C-c C-o
;; - [2026-12-07 Mon] C-c C-o and C-u C-c C-o on a file link to an HTML file both open it in a new Brave window; C-u used to open it in a new Emacs frame. Test: [[file:tests/test_open_html_in_brave.el]].
;; - [2026-11-01 Sun] C-u C-c C-o on a URL in a property drawer (e.g. =:SOURCE_URL:=), comment or keyword line now opens a new Brave window; Org parses those lines as non-links, so they had gone through ~browse-url~ to a tab in the last-used Brave window. Test case "property-url" in [[file:tests/test_open_link_new_window.el]].
;; - [2026-10-18 Sun] C-u C-c C-o on a heading or an agenda line now opens the link picked from the entry in a new window; test: [[file:tests/test_open_link_new_window.el]].
;; - In the agenda, C-c C-o runs Org's own ~org-agenda-open-link~, which never calls ~my-org-open-at-point~; with C-u it shows the same link picker but opens the pick in the current frame, so ~org-agenda-mode-map~ binds C-c C-o to ~my-org-agenda-open-link~. Picked relative ~file:~ links are expanded in the entry's own buffer; otherwise they resolve against the home folder. Jeff confirmed the agenda path works on [2026-10-18 Sun].

(defun my-org-open-in-brave-new-window (link)
  "Open the LINK in Brave browser in a new window."
  (start-process "brave-new-window" nil "brave-browser" "--new-window" link))

(defun org-link-frame-open-id-or-file-in-new-frame (link &optional link-type)
  "Open the FILE or ID LINK in a new frame.
LINK-TYPE defaults to the type of the link at point."
  (let ((location (cond
                   ((string= (or link-type (org-element-property :type (org-element-context))) "id")
                    (org-id-find link 'marker))
                   (t
                    link)))) ; Assume it's a file link directly usable by `find-file-noselect`
    (if (markerp location)
        (progn
          (select-frame (make-frame))
          (switch-to-buffer (marker-buffer location))
          (goto-char location)
          (org-fold-show-context 'link-search)
          (recenter-top-bottom 0))
      (select-frame (make-frame))
      (find-file link))))

(defun my-org-open-link-in-new-window (link-type raw-link link-path)
  "Open a link of LINK-TYPE in a new Brave window (URLs, HTML files) or Emacs frame (ID, file)."
  (cond
   ((or (string= link-type "http") (string= link-type "https"))
    (my-org-open-in-brave-new-window raw-link))
   ((and (string= link-type "file") (string-match-p "\\.x?html?\\'" link-path))
    (my-org-open-in-brave-new-window (expand-file-name link-path)))
   ((or (string= link-type "id") (string= link-type "file"))
    (org-link-frame-open-id-or-file-in-new-frame link-path link-type))
   (t
    (message "No special handling for this link type: %s" link-type))))

(defun my-org-open-picked-link-in-new-window (buffer pos &optional line)
  "Offer the links of the entry at POS in BUFFER and open the pick in a new window.
LINE is extra text to search for a link, as the agenda passes its entry line."
  ;; Org's link picker returns a link string (a list after RET), parsed back
  ;; into a link element. File paths are expanded in BUFFER, since the new
  ;; frame's buffer has a different `default-directory'.
  (dolist (s (ensure-list (car (org-offer-links-in-entry buffer pos nil line))))
    (with-current-buffer buffer
      (let ((link (with-temp-buffer
                    (let ((org-inhibit-startup nil))
                      (insert s)
                      (org-mode)
                      (goto-char (point-min))
                      (org-element-link-parser)))))
        (when link
          (let ((type (org-element-property :type link))
                (path (org-element-property :path link)))
            (my-org-open-link-in-new-window
             type (org-element-property :raw-link link)
             (if (string= type "file") (expand-file-name path) path))))))))

(defun my-org-open-at-point (&optional arg)
  "Open the link at point.
Use a new window in Brave if ARG is non-nil and the link is a URL,
including a URL in a property drawer, comment or keyword line.
Open in a new Emacs frame if ARG is non-nil for ID or file links.
On a heading with ARG, pick one of the entry's links and open it the same way.
On citations, use js/citar-open-smart (PDF > DOI > URL).
With prefix arg on citations, skip PDF and open DOI > URL."
  (interactive "P")
  (let* ((context (org-element-context))
         (etype (org-element-type context))
         (link-type (org-element-property :type context))
         (raw-link (org-element-property :raw-link context))
         (link-path (org-element-property :path context)))
    (cond
     ;; Citation: smart open (PDF > DOI > URL); C-u skips PDF
     ;; Works anywhere in [cite:@key] — not just after the @
     ((memq etype '(citation citation-reference))
      (let ((key (if (eq etype 'citation-reference)
                     (org-element-property :key context)
                   ;; cursor on [cite: prefix — scan forward for first @key
                   (save-excursion
                     (let ((begin (org-element-property :begin context))
                           (end   (org-element-property :end   context)))
                       (goto-char begin)
                       (when (re-search-forward "@\\([-[:alnum:]_:.]+\\)" end t)
                         (match-string-no-properties 1)))))))
        (when key
          (js/citar-open-smart key arg))))
     ;; Prefix arg: special handling for links
     ((and arg link-type)
      (my-org-open-link-in-new-window link-type raw-link link-path))
     ;; Prefix arg on a heading: pick one of the entry's links
     ((and arg (memq etype '(headline inlinetask)))
      (my-org-open-picked-link-in-new-window (current-buffer) (point)))
     ;; Prefix arg on a URL Org does not parse as a link (a property value,
     ;; a comment, a keyword line): Org's own opener would hand it to
     ;; `browse-url', which adds a tab to the last-used Brave window.
     ((and arg (thing-at-point 'url t))
      (my-org-open-in-brave-new-window (thing-at-point 'url t)))
     ;; Default
     (t (org-open-at-point)))))

(defun my-org-agenda-open-link (&optional arg)
  "Open a link of the agenda entry at point.
With ARG, pick one of the entry's links and open it in a new window.
Without ARG, run `org-agenda-open-link'."
  (interactive "P")
  (let ((marker (or (org-get-at-bol 'org-hd-marker)
                    (org-get-at-bol 'org-marker))))
    (if (and arg marker)
        (my-org-open-picked-link-in-new-window
         (marker-buffer marker) marker
         (buffer-substring (line-beginning-position) (line-end-position)))
      (org-agenda-open-link))))

;; Rebind C-c C-o in org mode and the agenda to our custom functions
(define-key org-mode-map (kbd "C-c C-o") 'my-org-open-at-point)
(with-eval-after-load 'org-agenda
  (define-key org-agenda-mode-map (kbd "C-c C-o") 'my-org-agenda-open-link))
;; Checkboxes

;; (defun org-toggle-checkbox-and-children ()
;;   "Toggle checkbox and all children checkboxes."
;;   (interactive)
;;   (save-excursion
;;     (let* ((parent-indent (current-indentation))
;;            (end (save-excursion
;;                   (org-end-of-subtree)
;;                   (point)))
;;            (current-checkbox (save-excursion
;;                              (beginning-of-line)
;;                              (when (re-search-forward "\\[[ X-]\\]" (line-end-position) t)
;;                                (match-string 0))))
;;            (new-state (if (equal current-checkbox "[ ]") "[X]" "[ ]")))
;;       ;; Toggle the parent checkbox
;;       (beginning-of-line)
;;       (when (re-search-forward "\\[[ X-]\\]" (line-end-position) t)
;;         (replace-match new-state))
;;       ;; Toggle all children checkboxes
;;       (forward-line)
;;       (while (< (point) end)
;;         (let ((line-start (point)))
;;           (when (and (> (current-indentation) parent-indent)
;;                     (re-search-forward "\\[[ X-]\\]" (line-end-position) t))
;;             (replace-match new-state)
;;             (goto-char line-start)))
;;         (forward-line 1)))))

;; ;; Bind it to a convenient key
;; (define-key org-mode-map (kbd "C-c x") 'org-toggle-checkbox-and-children)

;; - [ ] a set
;;   - [ ] of
;;     - [ ] nested
;;     - [ ] check
;;       - [ ] boxes

;; A heading's checkbox cookie sets its TODO state (=js/org-checkbox-auto-state=, below). Checking the last box counted by the cookie sets a heading that is not done to DONE. Checking a box that leaves the cookie between empty and full sets a TODO heading to INPROCESS, when INPROCESS is a keyword in the buffer; other states stay as they are. Live check: =scripts/test-checkbox-auto-inprocess.sh=. Published versions run the same kind of function on =org-checkbox-statistics-hook= and set the wrong state with these TODO keywords. The [[https://orgmode.org/worg/org-hacks.html#mark-done-when-all-checkboxes-checked][Worg Org Hacks function]] and its guarded [[https://emacs.stackexchange.com/questions/19843/how-to-automatically-adjust-an-org-task-state-with-its-children-checkboxes][Emacs Stack Exchange 19843]] variant set CLOSEOUT, the first done keyword, and set INPROCESS back to TODO while the list is incomplete. [[https://github.com/ag91/org-active-statistics][ag91/org-active-statistics]] makes the same INPROCESS-to-TODO change. [[https://elpa.gnu.org/packages/org-edna.html][org-edna]] acts only on a change to a done state, so a checkbox toggle never reaches it. A heading with a repeater repeats as with =C-c C-t d=. Its boxes are cleared for the next cycle only with =:RESET_CHECK_BOXES: t= (org-checklist). Without that property, the next cycle starts complete and checking a box never triggers the change to DONE. These results come from 2026-10-17 tests: =emacs -Q= batch runs with these TODO keywords, and temporary buffers in the running Emacs covering =+1d=, =+1d= with =RESET_CHECK_BOXES=, and =REPEAT_CRON=.

;; #+name: org-checkbox-auto-state

(defun js/org-checkbox-auto-state ()
  "Set the heading's TODO state from the checkbox cookie on its line.
The cookie is the first [n/m] or [p%] on the heading line.  A heading
with a TODO keyword that is not done becomes DONE when every box is
checked.  A TODO heading becomes INPROCESS when some but not all boxes
are checked, if INPROCESS is a keyword in the buffer."
  (save-excursion
    (org-back-to-heading t)
    (let ((state (org-get-todo-state)))
      (when (and state
                 (not (org-entry-is-done-p))
                 (re-search-forward
                  "\\[\\(?:\\([0-9]+\\)%\\|\\([0-9]+\\)/\\([0-9]+\\)\\)\\]"
                  (line-end-position) t))
        (let* ((pct (match-beginning 1))
               (checked (string-to-number (match-string (if pct 1 2))))
               (total (if pct 100 (string-to-number (match-string 3)))))
          (cond
           ((and (> total 0) (= checked total))
            ;; Name DONE: (org-todo 'done) takes the first done keyword, CLOSEOUT.
            (org-todo "DONE"))
           ((and (< 0 checked total)
                 (equal state "TODO")
                 (member "INPROCESS" org-todo-keywords-1))
            (org-todo "INPROCESS"))))))))

(add-hook 'org-checkbox-statistics-hook #'js/org-checkbox-auto-state)

;; A =[-]= box counts as half a checked box in checkbox cookies. One =[-]= and two =[X]= among 11 boxes give =[22%]= (2.5/11, rounded down). This covers the =[-]= that Org sets on a parent whose sub-items are partly checked: with =COOKIE_DATA: recursive=, where Org counts a parent box as a box of its own, one checked sub-item two levels down adds 0.5 for each partly checked parent above it. An =[n/m]= cookie prints the whole part of the count, so =[X]= plus =[-]= shows as =[1/2]=. A list whose only progress is a =[-]= moves a TODO heading to INPROCESS through =js/org-checkbox-auto-state=; DONE still needs every box =[X]=. Org counts checked boxes with one =(cl-count "[X]" ...)= call inside =org-update-checkbox-count= (Org 9.7.11), and the advice rebinds =cl-count= for that call. A version that gives half credit only to a hand-set =[-]= would need a copy of that function, because =org-list-get-checkbox= is a =defsubst= compiled into it. Live check: =scripts/test-checkbox-partial-half.sh=. A hand-set =[-]= comes from the three-state toggle in [[id:0f435c0d-0492-480c-8c25-3ddcd626e168][Checkbox intermediate states!]].

;; #+name: org-checkbox-count-partial-half

(defun js/org-checkbox-count-partial-half (orig &rest args)
  "Run ORIG, Org's checkbox counter, counting each [-] box as half checked."
  (let ((count (symbol-function 'cl-count)))
    (cl-letf (((symbol-function 'cl-count)
               (lambda (item seq &rest keys)
                 (if (equal item "[X]")
                     (+ (apply count "[X]" seq keys)
                        (* 0.5 (apply count "[-]" seq keys)))
                   (apply count item seq keys)))))
      (apply orig args))))

(advice-add 'org-update-checkbox-count :around #'js/org-checkbox-count-partial-half)

;; =C-c r= resets a heading without completing it, in an Org buffer or on an agenda line. The heading goes back to the first keyword of its own TODO sequence (DONE to TODO, COMPLETE to FUTURE, LAPSED to CLEAN), and every checkbox in its subtree becomes =[ ]=. Repeater timestamps do not move, because Org shifts a repeater only on a change to a done state. A CLOSED line is removed. No state-change line goes into the LOGBOOK. Live check: =scripts/test-org-reset-entry.sh=.

;; #+name: org-reset-entry

(defun my/org-reset-entry ()
  "Set the heading at point to the first keyword of its TODO sequence.
Uncheck every checkbox in the subtree.  Repeater timestamps do not move,
a CLOSED line is removed, and no state-change line is logged."
  (interactive "*")
  (save-excursion
    (org-back-to-heading t)
    (let* ((state (org-get-todo-state))
           (head (and state (org-get-todo-sequence-head state))))
      (when (and head (not (equal state head)))
        ;; Binding `org-inhibit-logging' to t would also keep the CLOSED line.
        (let ((org-todo-log-states nil))
          (org-todo head))))
    (org-reset-checkbox-state-subtree)))

(defun my/org-agenda-reset-entry ()
  "Run `my/org-reset-entry' on the agenda item at point.
Update every agenda line for that heading."
  (interactive)
  (org-agenda-check-no-diary)
  (let* ((hdmarker (or (org-get-at-bol 'org-hd-marker) (org-agenda-error)))
         (inhibit-read-only t)
         newhead)
    (org-with-remote-undo (marker-buffer hdmarker)
      (org-with-point-at hdmarker
        (my/org-reset-entry)
        (setq newhead (org-get-heading)))
      (forward-line 0)
      (save-window-excursion
        (org-agenda-change-all-lines newhead hdmarker 'fixface)))))

(define-key org-mode-map (kbd "C-c r") #'my/org-reset-entry)
(with-eval-after-load 'org-agenda
  (define-key org-agenda-mode-map (kbd "C-c r") #'my/org-agenda-reset-entry))
;; Capture

;; Make C-o a prefix key
(define-prefix-command 'jg-C-o-map)
(global-set-key (kbd "C-o") #'jg-C-o-map)

;; Bind C-o c to org-capture
(define-key jg-C-o-map (kbd "c") #'org-capture)
;; Documentation

(with-eval-after-load 'ox-latex
  (add-to-list 'org-latex-classes
               '("documentation"
                 "\\documentclass{article}
                 \\usepackage{/home/jeszyman/repos/latex/sty/documentation}
                 [NO-DEFAULT-PACKAGES]
                 [NO-PACKAGES]
                 [EXTRA]
                 \\begin{document}
                 \\tableofcontents
                 \\vspace{1cm}"
                 ("\\section{%s}" . "\\section{%s}")
                 ("\\subsection{%s}" . "\\subsection{%s}")
                 ("\\subsubsection{%s}" . "\\subsubsection{%s}")
                 ("\\paragraph{%s}" . "\\paragraph{%s}")
                 ("\\subparagraph{%s}" . "\\subparagraph{%s}"))))
;; iCalendar

(setq org-icalendar-with-timestamps 'active)
(setq org-icalendar-use-scheduled t)
(setq org-icalendar-use-deadline nil)
(setq org-icalendar-include-todo t)
(setq org-icalendar-exclude-tags (list "noexport"))
(setq org-icalendar-include-body '1)
(setq org-icalendar-alarm-time '5)
(setq org-icalendar-store-UID t) ;;Required for syncs
(setq org-icalendar-timezone "America/Chicago")
(setq org-agenda-default-appointment-duration 30)
(setq org-icalendar-combined-agenda-file "/tmp/org.ics")
;; Properties

(setq org-use-property-inheritance t)
;; (browse-org-table-urls-by-name)
;; - Reads the named table from the current buffer (org-element-parse-buffer), so a call from emacsclient with any buffer other than work.org current finds no table and opens nothing; run it inside work.org. [2026-10-24 Sat]: Afternoon closeout step 1.4 opened no URLs on the first try for this reason.

(defun browse-org-table-urls-by-name (table-name)
  "Browse URLs listed in an Org-mode table identified by TABLE-NAME.
TABLE-NAME is the name of the table identified as #+name."

  (interactive "sEnter table name: ")
  (let* ((element (ignore-errors
                    (org-element-map (org-element-parse-buffer) 'table
                      (lambda (el)
                        (when (string= (org-element-property :name el) table-name)
                          el))
                      nil t))))
    (if (not element)
        (message "Table with name %s not found" table-name)
      (let ((table-begin (org-element-property :contents-begin element))
            (table-end (org-element-property :contents-end element)))
        (if (or (null table-begin) (null table-end))
            (message "No contents found for the table with name %s" table-name)
          (let ((table-content (buffer-substring-no-properties table-begin table-end)))
            (with-temp-buffer
              (insert table-content)
              (goto-char (point-min))
              (let ((urls (mapcar #'car (org-table-to-lisp))))
                (if (not urls)
                    (message "No URLs found in the table with name %s" table-name)
                  (apply #'start-process "brave-browser" nil "brave-browser" "--new-window" urls)
                  (message "Opened URLs from table with name %s" table-name))))))))))
;; Agenda

(global-set-key "\C-ca" 'org-agenda)

(setq org-agenda-repeating-timestamp-show-all nil)
(setq org-sort-agenda-notime-is-late nil)
(setq org-agenda-start-on-weekday nil)
(setq org-agenda-remove-tags t)
(setq org-agenda-skip-scheduled-if-done t)

(setq org-agenda-files
      (append
       ;; Always include the main org directory
       (list "~/repos/org/")

       ;; Add .org files from each subdirectory in ~/repos/
       (cl-remove-if-not
        #'file-exists-p  ;; only keep paths that actually exist
        (mapcar (lambda (d)
                  ;; Construct path like ~/repos/foo/foo.org for each subdir ~/repos/foo/
                  (let ((f (expand-file-name
                            (concat (file-name-nondirectory (directory-file-name d)) ".org")
                            d)))
                    f))
                ;; Get all subdirectories (excluding . and ..) in ~/repos/
                (directory-files "~/repos/" t "^[^.]+" t)))))

(setq org-agenda-skip-unavailable-files t)

(setq org-agenda-use-tag-inheritance t)
;;  http://stackoverflow.com/questions/36873727/make-org-agenda-full-screen
(setq org-agenda-window-setup (quote only-window))
(setq org-agenda-todo-ignore-time-comparison-use-seconds t)

;;; Based on http://article.gmane.org/gmane.emacs.orgmode/41427
  (defun my-skip-tag(tag)
    "Skip entries that are tagged TAG"
    (let* ((entry-tags (org-get-tags-at (point))))
      (if (member tag entry-tags)
          (progn (outline-next-heading) (point))
        nil)))
;; Needed for no y/n prompt at linked agenda execution
(setq org-confirm-elisp-link-function nil)
;; Jumping from the agenda to an entry (RET, TAB) saves the agenda position
;; on the org mark ring, so C-$ (org-mark-ring-goto) returns to the agenda
;; the same way it returns from a followed link.
(defun my/org-agenda-push-mark (&rest _)
  "Save the agenda position on the org mark ring so C-$ returns to it."
  (org-mark-ring-push))

(with-eval-after-load 'org-agenda
  (advice-add 'org-agenda-switch-to :before #'my/org-agenda-push-mark)
  (advice-add 'org-agenda-goto :before #'my/org-agenda-push-mark))

;; #+name: agenda-scroll-to-top

;; When a date block is taller than the window, org-agenda-list puts the last
;; line at the window bottom with (recenter -1); multi-block views then move
;; point to the top but the window keeps that scroll position. Resetting the
;; window start as well opens every new agenda at its first line. A refresh
;; (r, g) is left alone: org-agenda-redo binds org-agenda-keep-modes to t and
;; puts point back on its line after this hook, and a forced window start would
;; make the next redisplay pull point back into the top screenful (g does not
;; recenter afterwards). A line redraw after a priority or TODO state change
;; (org-agenda-change-all-lines) runs this hook narrowed to the edited line, so a
;; narrowed buffer is left alone too. Depth 100 runs this after the other finalize
;; hooks, some of which insert lines.
(defun js/agenda-scroll-to-top ()
  "Show a newly built agenda buffer from its first line; leave refreshes and line redraws alone."
  (unless (or org-agenda-keep-modes (buffer-narrowed-p))
    (goto-char (point-min))
    (when-let ((win (get-buffer-window (current-buffer))))
      (set-window-start win (point-min)))))

(add-hook 'org-agenda-finalize-hook #'js/agenda-scroll-to-top 100)
;; :plain link type
;; https://claude.ai/chat/c775f0eb-fa91-45b4-82d6-e1a0df8b5526
;; #+name: org_plain_links

(defun org-plain-follow (id _)
  "Follow a plain link as if it were an ID link."
  (interactive "sOrg ID: ")
  (org-id-open id nil))

(defun org-plain-export (link description format info)
  "Exports a plain link.
   - For 'org' format (internal Org buffer display), show full link.
   - For final external exports (HTML, LaTeX, ASCII), show only the description."
  ;; 'link' is the path part (e.g., "5827ecc7-04d7-4af4-8844-4e68d1b38aca")
  ;; 'description' is the label (e.g., "No social media")
  (pcase format
    ;; If the format is 'org' (for internal Org conversion/display,
    ;; typically what org-babel uses for :results table)
    ('org
     (format "[[plain:%s][%s]]" link description)) ; Reconstruct the full Org link

    ;; For standard export backends (HTML, LaTeX, ASCII)
    ((or 'html 'latex 'ascii)
     (or description link)) ; Return only the description (label), or link if no description

    ;; For any other format (fallback), just return the description or link
    (_ (or description link))))

(org-link-set-parameters "plain"
                         :follow #'org-plain-follow
                         :complete #'org-id-complete ; Optional, but good for consistency
                         :export #'org-plain-export  ; Point to this refined export function
                         :face 'org-link) ; Optional: Style the link like other Org links

(provide 'ol-plain)

(with-eval-after-load 'org
  (require 'ol-plain))
;; org-image-actual-width
;; When set as a list as below, 300 pixels will be the default, but another width can be specified through ATTR, e.g. #+ATTR_ORG: :width 800px

(setq org-image-actual-width '(300))
;; gfx: graphics store abbreviation
;; Shared graphics store for figures reused across presentations, grants, and manuscripts. Written as =[[gfx:papers/koelsche2021-fig1b.png]]=; org expands the path at export, so the same link resolves on every machine.

;; Also defined in [[file:~/repos/latex/latex.org][latex.org]] → =latex_init.el=: the batch exporter runs =emacs -Q= and loads no user init. Without the abbreviation defined there, the image is dropped from the =.tex= with no error and a clean compile.

(setq org-link-abbrev-alist
      '(("gfx" . "file:~/career/graphics/%s")))
;; Checkbox intermediate states!

;; https://claude.ai/chat/81ca7e51-65b4-4c0d-892b-a94861979890

;; A =[-]= box counts as half a checked box in checkbox cookies: [[id:0279ab76-5bf6-43a3-92eb-819f99657bf4][Checkboxes]].

;; Enhanced Org mode checkbox toggling with three states
;; States: [ ] (empty) -> [-] (partial/in-progress) -> [X] (done) -> [ ] (cycle)
;; Fixed to work correctly with nested checkboxes and prefix arguments

(defun my/get-list-item-indentation ()
  "Get the indentation level of the current list item."
  (save-excursion
    (beginning-of-line)
    (if (looking-at "^\\(\\s-*\\)\\([-+*]\\|[0-9]+[.)]\\)")
        (length (match-string 1))
      0)))

(defun my/find-parent-checkbox ()
  "Find the parent checkbox of the current item, if any."
  (let ((current-indent (my/get-list-item-indentation)))
    (save-excursion
      (forward-line -1)
      (while (and (not (bobp))
                  (or (not (looking-at "^\\s-*\\([-+*]\\|[0-9]+[.)]\\)"))
                      (>= (my/get-list-item-indentation) current-indent)))
        (forward-line -1))
      (when (and (looking-at "^\\s-*\\([-+*]\\|[0-9]+[.)]\\)")
                 (< (my/get-list-item-indentation) current-indent)
                 (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t))
        (point-at-bol)))))

(defun my/get-child-checkboxes (parent-line)
  "Get all child checkboxes of the given parent line."
  (let ((parent-indent (save-excursion
                         (goto-char parent-line)
                         (my/get-list-item-indentation)))
        (children '()))
    (save-excursion
      (goto-char parent-line)
      (forward-line 1)
      (while (and (not (eobp))
                  (or (looking-at "^\\s-*$")  ; blank line
                      (> (my/get-list-item-indentation) parent-indent)))
        (when (and (looking-at "^\\s-*\\([-+*]\\|[0-9]+[.)]\\)")
                   (= (my/get-list-item-indentation) (+ parent-indent 2))  ; direct children
                   (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t))
          (push (match-string 1) children))
        (forward-line 1)))
    (reverse children)))

(defun my/update-parent-checkbox (parent-line)
  "Update parent checkbox based on children states."
  (let ((children (my/get-child-checkboxes parent-line)))
    (when children
      (let ((all-checked (cl-every (lambda (state) (string= state "X")) children))
            (none-checked (cl-every (lambda (state) (string= state " ")) children))
            (some-partial (cl-some (lambda (state) (string= state "-")) children)))
        (save-excursion
          (goto-char parent-line)
          (when (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)
            (let ((checkbox-start (match-beginning 0)))
              (goto-char checkbox-start)
              (delete-char 3)
              (cond
               (all-checked (insert "[X]"))
               ((or some-partial (not none-checked)) (insert "[-]"))
               (t (insert "[ ]"))))))))))

(defun my/has-child-checkboxes (line)
  "Check if the given line has child checkboxes. Simple version."
  (let ((parent-indent (save-excursion
                         (goto-char line)
                         (my/get-list-item-indentation))))
    (save-excursion
      (goto-char line)
      (forward-line 1)
      ;; Look at the very next non-empty line
      (while (and (not (eobp))
                  (looking-at "^\\s-*$"))
        (forward-line 1))
      ;; If the next line exists and is more indented with a checkbox, we have a child
      (and (not (eobp))
           (looking-at "^\\s-*\\([-+*]\\|[0-9]+[.)]\\)")
           (> (my/get-list-item-indentation) parent-indent)
           (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)))))

(defun my/set-descendant-checkboxes (parent-line state)
  "Set every checkbox nested under the item at PARENT-LINE to STATE (\"X\" or \" \")."
  (let ((parent-indent (save-excursion
                         (goto-char parent-line)
                         (my/get-list-item-indentation))))
    (save-excursion
      (goto-char parent-line)
      (forward-line 1)
      (while (and (not (eobp))
                  (or (looking-at "^\\s-*$")
                      (> (current-indentation) parent-indent)))
        (when (looking-at "^\\s-*\\(?:[-+*]\\|[0-9]+[.)]\\)\\s-+\\[\\([X -]\\)\\]")
          (replace-match state t t nil 1))
        (forward-line 1)))))

(defun my/org-toggle-checkbox-three-state (&optional use-three-states)
  "Toggle checkbox with three states: [ ], [-], [X].
If USE-THREE-STATES is non-nil, cycle through all three states.
Otherwise, use default Org behavior ([ ] <-> [X]).
Automatically updates parent checkboxes.
Parent checkboxes with children cannot be directly toggled."
  (interactive)
  (save-excursion
    (beginning-of-line)
    (when (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)
      (let ((current-state (match-string 1))
            (checkbox-start (match-beginning 0))
            (current-line (point-at-bol)))
        ;; Debug: let's temporarily disable the parent check to see if basic functionality works
        ;; (if (my/has-child-checkboxes current-line)
        ;;     (message "Cannot toggle parent checkbox directly - toggle children instead")
        (progn
          (goto-char checkbox-start)
          (cond
           ;; With three-state mode, cycle through all states
           (use-three-states
            (cond
             ((string= current-state " ")
              (delete-char 3)
              (insert "[-]"))
             ((string= current-state "-")
              (delete-char 3)
              (insert "[X]"))
             ((string= current-state "X")
              (delete-char 3)
              (insert "[ ]"))))
           ;; Without three-state mode, use default behavior (empty <-> checked)
           (t
            (cond
             ((string= current-state " ")
              (delete-char 3)
              (insert "[X]"))
             ((string= current-state "X")
              (delete-char 3)
              (insert "[ ]"))
             ((string= current-state "-")
              (delete-char 3)
              (insert "[X]")))))
          ;; Checking or unchecking a box does the same to every box nested under it
          (let ((new-state (save-excursion
                             (goto-char checkbox-start)
                             (and (looking-at "\\[\\([X ]\\)\\]") (match-string 1)))))
            (when new-state
              (my/set-descendant-checkboxes current-line new-state)))
          ;; Update parent checkbox if it exists
          (let ((parent-line (my/find-parent-checkbox)))
            (when parent-line
              (my/update-parent-checkbox parent-line)))
          ;; Update statistics cookies (e.g., [0%] or [/])
          (org-update-checkbox-count-maybe)
          (when (org-at-heading-p)
            (org-update-parent-todo-statistics)))))))

;; Alternative function that always cycles through three states
(defun my/org-cycle-checkbox-three-state ()
  "Always cycle through three checkbox states: [ ] -> [-] -> [X] -> [ ]"
  (interactive)
  (save-excursion
    (beginning-of-line)
    (when (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)
      (let ((current-state (match-string 1))
            (checkbox-start (match-beginning 0)))
        (goto-char checkbox-start)
        (cond
         ((string= current-state " ")
          (delete-char 3)
          (insert "[-]"))
         ((string= current-state "-")
          (delete-char 3)
          (insert "[X]"))
         ((string= current-state "X")
          (delete-char 3)
          (insert "[ ]")))))))

;; Helper function to check if we're on a checkbox line
(defun my/org-on-checkbox-line-p ()
  "Return t if current line contains a checkbox."
  (save-excursion
    (beginning-of-line)
    (re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)))

;; Custom command that handles prefix arguments properly
(defun my/org-checkbox-dwim ()
  "Do what I mean with checkboxes.
With no prefix: toggle between [ ] and [X]
With C-u prefix: cycle through [ ], [-], [X]"
  (interactive)
  (if (my/org-on-checkbox-line-p)
      (my/org-toggle-checkbox-three-state current-prefix-arg)
    (org-ctrl-c-ctrl-c)))

;; Setup the keybindings
(with-eval-after-load 'org
  ;; Ensure cl-lib is available for cl-every and cl-some
  (require 'cl-lib)

  ;; Method 1: Replace C-c C-c entirely for checkbox lines
  (defun my/org-ctrl-c-ctrl-c-replacement ()
    "Replacement for C-c C-c that handles three-state checkboxes."
    (interactive)
    (if (my/org-on-checkbox-line-p)
        (my/org-toggle-checkbox-three-state current-prefix-arg)
      (call-interactively #'org-ctrl-c-ctrl-c)))

  ;; Bind our custom command
  (define-key org-mode-map (kbd "C-c C-c") #'my/org-ctrl-c-ctrl-c-replacement)

  ;; Optional: Add a direct keybinding for the three-state cycle
  (define-key org-mode-map (kbd "C-c C-x c") #'my/org-cycle-checkbox-three-state))

;; Alternative Method 2: Using advice (uncomment if you prefer this approach)
;; (with-eval-after-load 'org
;;   (defun my/org-ctrl-c-ctrl-c-advice (orig-fun &rest args)
;;     "Advice for org-ctrl-c-ctrl-c to handle three-state checkboxes."
;;     (if (my/org-on-checkbox-line-p)
;;         (my/org-toggle-checkbox-three-state current-prefix-arg)
;;       (apply orig-fun args)))
;;
;;   (advice-add 'org-ctrl-c-ctrl-c :around #'my/org-ctrl-c-ctrl-c-advice))

;; Enhanced version that also handles creation of new checkboxes
(defun my/org-toggle-checkbox-enhanced (&optional use-three-states)
  "Toggle checkbox or create one if none exists.
If USE-THREE-STATES is non-nil, cycle through all three states."
  (interactive)
  (save-excursion
    (beginning-of-line)
    (cond
     ;; If there's already a checkbox, toggle it
     ((re-search-forward "\\[\\([X -]\\)\\]" (line-end-position) t)
      (let ((current-state (match-string 1))
            (checkbox-start (match-beginning 0)))
        (goto-char checkbox-start)
        (cond
         (use-three-states
          (cond
           ((string= current-state " ")
            (delete-char 3)
            (insert "[-]"))
           ((string= current-state "-")
            (delete-char 3)
            (insert "[X]"))
           ((string= current-state "X")
            (delete-char 3)
            (insert "[ ]"))))
         (t
          (cond
           ((string= current-state " ")
            (delete-char 3)
            (insert "[X]"))
           ((or (string= current-state "X") (string= current-state "-"))
            (delete-char 3)
            (insert "[ ]")))))))
     ;; If on a list item without checkbox, create one
     ((save-excursion
        (beginning-of-line)
        (re-search-forward "^\\s-*\\([-+*]\\|[0-9]+[.)]\\)\\s-+" (line-end-position) t))
      (goto-char (match-end 0))
      (insert "[ ] ")))))

;; Optional: Visual enhancement - different faces for different states
(with-eval-after-load 'org
  (font-lock-add-keywords
   'org-mode
   '(("\\(\\[X\\]\\)" 1 '(:foreground "green" :weight bold))
     ("\\(\\[-\\]\\)" 1 '(:foreground "orange" :weight bold))
     ("\\(\\[ \\]\\)" 1 '(:foreground "red")))))

;; Usage instructions:
;; Method used: Direct key replacement
;; 1. C-c C-c on checkbox: toggles between [ ] and [X] (default behavior)
;; 2. C-u C-c C-c on checkbox: cycles through [ ] -> [-] -> [X] -> [ ]
;; 3. C-c C-x c: always cycles through all three states
;; 4. C-c C-c on non-checkbox: normal org-ctrl-c-ctrl-c behavior
;; Editing text

;;https://emacs.stackexchange.com/questions/12701/kill-a-line-deletes-the-line-but-leaves-a-blank-newline-character
(setq kill-whole-line t)
;; bibtex

(setq reftex-default-bibliography '("~/repos/org/bib.bib"))

;; see org-ref for use of these variables

(setq bibtex-completion-bibliography "~/repos/org/bib.bib"
      bibtex-completion-library-path "~/library"
      bibtex-completion-notes-path "~/repo/org/notes")
;; Stop bibtex-mode's stealthy idle re-parsing of the large bib.bib. bibtex-mode
;; creates the idle timer in its body then runs this hook, which cancels it; the
;; `unless bibtex-parse-idle-timer' guard in bibtex-mode then prevents recreation.
;; (citar/org-cite/reftex keep their own caches, so nothing depends on it.)
(add-hook 'bibtex-mode-hook
          (lambda ()
            (when (timerp bibtex-parse-idle-timer)
              (cancel-timer bibtex-parse-idle-timer))))
;; get-bibtex-from-doi

(defun get-bibtex-from-doi (dois-string)
  "Get BibTeX entry or entries from one or more DOIs and insert them at point.
You can enter multiple DOIs separated by spaces.

For each DOI, if an entry with the same DOI is already present in
the current buffer (based on a `doi = {…}` field), that DOI is
skipped and nothing is inserted for it."
  (interactive "MDOI (space-separated for multiple): ")
  ;; Split the minibuffer input on whitespace into a list of DOIs.
  (let ((dois (split-string dois-string "[ \t\n]+" t)))
    (dolist (doi dois)
      ;; Normalize DOI: strip http(s)://(dx.)doi.org/ if present.
      (let* ((normalized-doi
              (replace-regexp-in-string
               "\\`https?://\\(dx\\.\\)?doi\\.org/" "" doi))
             (doi-field-regexp
              (concat "doi[[:space:]]*=[[:space:]]*[{\"]"
                      (regexp-quote normalized-doi)
                      "[}\"]")))
        ;; Check whether this DOI already exists in the current buffer.
        (if (save-excursion
              (goto-char (point-min))
              (re-search-forward doi-field-regexp nil t))
            (message "Entry with DOI %s already exists in this buffer, skipping"
                     normalized-doi)
          ;; Otherwise, fetch and insert it.
          (let ((url-mime-accept-string "text/bibliography;style=bibtex")
                bibtex-entry
                entry)
            ;; Retrieve BibTeX text from dx.doi.org.
            (let ((buf (url-retrieve-synchronously
                        (format "http://dx.doi.org/%s" normalized-doi))))
              (unless buf
                (error "Could not retrieve DOI %s" normalized-doi))
              (with-current-buffer buf
                (goto-char (point-max))
                (setq bibtex-entry
                      (buffer-substring
                       (string-match "@" (buffer-string))
                       (point))))
              (kill-buffer buf))
            ;; Decode and postprocess the BibTeX entry.
            (setq entry (decode-coding-string bibtex-entry 'utf-8))
            ;; Build key = first-author-lastname + year, e.g. tomczak2024.
            (when (string-match "author={\\([^,{}]+\\)" entry)
              (let* ((first-author (match-string 1 entry))
                     (lastname (replace-regexp-in-string "[^a-zA-Z]" "" first-author)))
                (when (string-match "year={\\([0-9]+\\)" entry)
                  (let* ((year (match-string 1 entry))
                         (new-key (downcase (concat lastname year))))
                    (setq entry
                          (replace-regexp-in-string
                           "@\\(\\w+\\){[^,]+,"
                           (format "@\\1{%s," new-key)
                           entry))))))
            ;; Insert and format this one entry at point.
            (insert entry "\n\n")
            (bibtex-fill-entry)))))))
;; python.el
;; https://github.com/gregsexton/ob-ipython/issues/28

(setq python-shell-completion-native-enable nil)

(add-hook 'python-base-mode-hook
  (lambda () (setq indent-tabs-mode nil)))

(setq python-indent-guess-indent-offset-verbose nil)
;; UTF8

(set-buffer-file-coding-system 'utf-8)
(prefer-coding-system 'utf-8)
(set-language-environment "UTF-8")

(defun js/force-utf8-on-revert ()
  "Ensure org buffers revert as UTF-8.
Prevents Syncthing mid-write race from setting no-conversion."
  (when (derived-mode-p 'org-mode)
    (setq-local coding-system-for-read 'utf-8-unix)))

(add-hook 'before-revert-hook #'js/force-utf8-on-revert)
;; Alpha key

(global-set-key (kbd "C-x a") (lambda () (interactive) (insert "α")))
;; org-execute-named-block-anywhere
;; https://claude.ai/chat/c12f61f1-0d93-4658-8d52-be64f45a12e0

(defun org-execute-named-block-anywhere (file block-name)
  "Execute a named source block from specified org file.
FILE is the path to the org file containing the block.
BLOCK-NAME is the name of the block to execute."
  (interactive "fFile: \nsBlock name: ")
  (let* ((original-buffer (current-buffer))
         (target-buffer (or (get-file-buffer file)
                           (find-file-noselect file)))
         info)
    (with-current-buffer target-buffer
      (save-excursion
        (goto-char (point-min))
        (if (re-search-forward (concat "^[ \t]*#\\+name:[ \t]*"
                                      (regexp-quote block-name) "[ \t]*$") nil t)
            (progn
              (setq info (org-babel-get-src-block-info t))
              (org-babel-execute-src-block nil info))
          (error "Named block %s not found" block-name))))
    (when (and (not (eq target-buffer original-buffer))
               (not (buffer-modified-p target-buffer))
               (not (get-file-buffer file)))
      (kill-buffer target-buffer))))
;; org-dot-render-all-formats
;; Render every Graphviz =dot= src block in the current Org buffer to all formats (SVG, PDF, PNG) — each a native =dot -T<fmt>= render of the one DOT source, so the PDF is true vector and nothing is re-rasterised from the SVG. Output goes to each block's =:file= basename; blocks marked =:eval no= are skipped unless called with a prefix arg. Use for a diagram that needs an inline-previewable SVG/PNG and a vector PDF for LaTeX/beamer from a single source.

(defun org-dot-render-all-formats (&optional force formats)
  "Render every Graphviz `dot' src block in the current Org buffer to FORMATS.

Each dot block that carries a :file header is the single source of truth; its
body is rendered natively (`dot -T<fmt>') to the :file basename with each
extension in FORMATS (default: svg, pdf, png).  No format-to-format conversion
happens — every output is an independent native render of the DOT, so the PDF is
true vector and nothing is re-rasterised from the SVG.  PNG is rendered at
300 dpi.  Output directories are created as needed and inline images refreshed.

Blocks marked :eval no / :eval never are skipped unless FORCE (interactively, a
prefix arg) is non-nil — this protects hand-maintained or export-frozen diagrams
from being silently re-rendered."
  (interactive "P")
  (let* ((formats (or formats '("svg" "pdf" "png")))
         (default-directory (file-name-directory (buffer-file-name)))
         (n 0) (skipped 0))
    (org-element-map (org-element-parse-buffer) 'src-block
      (lambda (sb)
        (when (string-equal "dot" (org-element-property :language sb))
          (let* ((info (org-babel-get-src-block-info t sb))
                 (params (nth 2 info))
                 (file (cdr (assq :file params)))
                 (noeval (member (cdr (assq :eval params)) '("no" "never")))
                 (body (org-element-property :value sb)))
            (cond
             ((not (and file body)) nil)
             ((and noeval (not force)) (setq skipped (1+ skipped)))
             (t
              (let ((stem (file-name-sans-extension file)))
                (when-let ((dir (file-name-directory stem)))
                  (make-directory dir t))
                (dolist (fmt formats)
                  (let* ((out (expand-file-name (concat stem "." fmt)))
                         (args (append (list (concat "-T" fmt))
                                       (when (string-equal fmt "png") '("-Gdpi=300"))
                                       (list "-o" out)))
                         (rc (with-temp-buffer
                               (insert body)
                               (apply #'call-process-region (point-min) (point-max)
                                      "dot" nil nil nil args))))
                    (unless (eq rc 0)
                      (error "dot -T%s failed (exit %s) on %s" fmt rc file))))
                (when (member "pdf" formats)
                  (let* ((pdfout (expand-file-name (concat stem ".pdf")))
                         (tmp (concat (file-name-sans-extension pdfout) "-crop.pdf")))
                    (when (and (file-exists-p pdfout)
                               (eq 0 (call-process "pdfcrop" nil nil nil pdfout tmp)))
                      (rename-file tmp pdfout t))))
                (setq n (1+ n)))))))))
    (when (derived-mode-p 'org-mode) (org-redisplay-inline-images))
    (message "org-dot-render-all-formats: %d rendered, %d skipped (:eval no) → %s"
             n skipped (string-join formats ", "))))
;; find-duplicate-lines

(defun find-duplicate-lines ()
  "Find and list all duplicate lines in the current buffer."
  (interactive)
  (let ((lines (make-hash-table :test 'equal))
        duplicates)
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (let ((line (buffer-substring-no-properties
                     (line-beginning-position) (line-end-position))))
          (if (gethash line lines)
              (push line duplicates)
            (puthash line t lines)))
        (forward-line 1)))
    (if duplicates
        (progn
          (with-output-to-temp-buffer "*Duplicate Lines*"
            (dolist (line (delete-dups duplicates))
              (princ line)
              (terpri)))
          (message "Duplicate lines found and listed in *Duplicate Lines* buffer."))
      (message "No duplicate lines found."))))
;; run-latex-at-point
;; - https://chatgpt.com/c/66f5c68c-8c4c-8005-b7c6-14665eadb848
;; - https://chatgpt.com/c/66f95df4-0dfc-8005-9e7b-c3f15c1ca924
;; - [[id:9fa465f4-68f7-45c5-966e-80084e2c8a05][emacs_export_header_to_latex.py]]

(defun run-latex-at-point ()
  "Extract the ID from the Org properties and run emacs-save and emacs-latex for the current file."
  (interactive)
  (let* ((id (org-entry-get (point) "ID"))
         (current-file (buffer-file-name))
         (output-buffer "*Latex Output*"))
    (if (not id)
        (message "No ID property found!")
      (with-current-buffer (get-buffer-create output-buffer)
        (erase-buffer))
      (let ((command (concat "source ~/repos/basecamp/lib/basecamp_functions.sh && emacs-save && /usr/bin/python3 ~/repos/latex/scripts/emacs_export_header_to_latex.py --org_file \""
                             current-file "\" --node_id \"" id "\"")))
        ;; Start the process without a process name
        (start-process-shell-command "latex-process" output-buffer command)
        ;; Display the output buffer
        (pop-to-buffer output-buffer)))))
;; export-org-table-by-name-to-csv

(defun export-org-table-by-name-to-csv (org-file table-name csv-file)
  "Export an org table with TABLE-NAME in ORG-FILE to CSV-FILE."
  (with-current-buffer (find-file-noselect org-file)
    (goto-char (point-min))
    (when (re-search-forward (concat "^#\\+NAME: " (regexp-quote table-name)) nil t)
      (forward-line)
      (org-table-export csv-file "orgtbl-to-csv"))))
;; AUCTeX
;; - [[https://www.gnu.org/software/auctex/manual/auctex.html#Quick-Start][documentation]]
;;   - [[https://www.gnu.org/software/auctex/manual/auctex/Folding.html][3.2 Folding Macros and Environments]]
;; - https://stackoverflow.com/questions/7587287/how-do-i-bind-latexmk-to-one-key-in-emacs-and-have-it-show-errors-if-there-are-a
;; - [[https://www.gnu.org/software/auctex/manual/auctex.html#Quick-Start][Quick start]]
;; - [[https://tex.stackexchange.com/questions/145318/how-to-make-auctex-not-prompt-me-on-c-c-c-c][stack:tex: How to make auctex not prompt me on C-c C-c]]
;; - [[https://tex.stackexchange.com/questions/20843/useful-shortcuts-or-key-bindings-or-predefined-commands-for-emacsauctex][stack:tex: Useful shortcuts or key bindings or predefined commands for emacs+AUCTeX]]
;; - https://piotrkazmierczak.com/2010/emacs-as-the-ultimate-latex-editor/

(use-package tex
  :ensure auctex
  :config
  (setenv "PATH" (concat "/usr/local/texlive/2021/bin/x86_64-linux:"
			 (getenv "PATH")))
  (add-to-list 'exec-path "/usr/local/texlive/2021/bin/x86_64-linux")
  (setq TeX-auto-save t
        TeX-parse-self t
        TeX-save-query nil
        TeX-view-program-selection '((output-pdf "Okular"))
        TeX-view-program-list '(("Okular" "okular %o"))))
(eval-after-load "tex"
  '(progn
     (add-to-list 'TeX-command-list
       '("LatexMk"
         "latexmk -pdf -f -pdflatex=pdflatex -shell-escape -interaction=nonstopmode %s"
         TeX-run-TeX nil t
         :help "Run LatexMk to build PDF"))
     (setq TeX-command-default "LatexMk")
     (setq TeX-view-program-selection '((output-pdf "Okular")))
     (setq TeX-view-program-list
           '(("Okular" ("okular --unique %o"))))))
;; Avy
;; [[https://github.com/abo-abo/avy][github: abo-abo/avy]] | [[https://karthinks.com/software/avy-can-do-anything/][Avy can do anything (karthinks)]]

(use-package avy
  :ensure t
  :config
  (defun avy-action-embark (pt)
    (unwind-protect
        (save-excursion
          (goto-char pt)
          (embark-act))
      (select-window
       (cdr (ring-ref avy-ring 0))))
    t)
  (setf (alist-get ?. avy-dispatch-alist) 'avy-action-embark)
  (defun avy-action-mark-word (pt)
    "Mark the whole word at PT."
    (goto-char pt)
    (mark-word 1)
    (activate-mark))
  (setf (alist-get ?m avy-dispatch-alist) 'avy-action-mark-word)
  (key-chord-mode 1)
  (key-chord-define-global "jj" 'avy-goto-char-timer))
;; Casual-avy
;; [[https://github.com/kickingvegas/casual-avy][github: kickingvegas/casual-avy]]

(use-package casual-avy
  :ensure t)
;; Use-package

(use-package blacken
  :after elpy
  :hook (elpy-mode . blacken-mode))
;; citar

;; Citar configuration for org-cite integration
(use-package citar
  :after org
  :init
  (require 'oc)  ;; Ensure org-cite is loaded before configuring citar

  :custom
  ;; Bibliography paths
  (org-cite-global-bibliography '("/home/jeszyman/repos/org/bib.bib"))
  (citar-bibliography org-cite-global-bibliography)
  (citar-library-paths '("~/library/"))   ;; PDF storage

  ;; Set citation processors
  (org-cite-insert-processor 'citar)
  (org-cite-follow-processor 'citar)
  (org-cite-activate-processor 'citar)

  ;; Display formatting
  (citar-display-transform-functions '((t . citar-clean-string)))

  (citar-templates
   '((main . "${author editor:30%sn}     ${date year issued:4}     ${title:48}")
     (suffix . "          ${=key= id:15}    ${=type=:12}    ${tags keywords:*}")
     (preview . "${author editor:%etal} (${year issued date}) ${title}, ${journal journaltitle publisher container-title collection-title}.\n")
     (note . "Notes on ${author editor:%etal}, ${title}")))

  ;; Visual configuration
  (citar-symbols `((file . ?)))  ;; Icon for PDFs only

  ;; Open PDFs and BibTeX entries
  (citar-open-functions
   '((file . (lambda (fpath) (call-process (if (eq system-type 'darwin) "open" "xdg-open") nil 0 nil fpath)))
     (bibtex . citar-open-bibtex-entry)))  ;; Add BibTeX option

  :config
  (define-key org-mode-map (kbd "C-c ]") 'org-cite-insert))

;; Configure file opening for citar
(setq citar-file-open-functions
      '(("html" . citar-file-open-external)
        ("pdf" . citar-file-open-external)  ;; Use system default for PDFs
        (t . find-file)))                   ;; Default to Emacs for others

(require 'oc-biblatex)

;; Entries are (STYLE VARIANT COMMAND MULTI-COMMAND DEMOTE). Extend the stock
;; list rather than replace it: the stock default already maps [cite:@key]
;; to \autocite{} and keeps /text, /noauthor, /nocite etc. working.
;; [cite/plain:@key] -> \cite{}, [cite/auto:@key] -> \autocite{}
(dolist (style '(("auto" nil "autocite" "autocites" nil)
                 ("plain" nil "cite" "cites" nil)))
  (add-to-list 'org-cite-biblatex-styles style))
(use-package embark
  :ensure t
  :demand t
  :bind
  (("C-." . embark-act)
   ("C-;" . embark-dwim)
   ("C-h B" . embark-bindings))
  :init
  (setq prefix-help-command #'embark-prefix-help-command)
  :config
  (add-to-list 'display-buffer-alist
               '("\\`\\*Embark Collect \\(Live\\|Completions\\)\\*"
                 nil
                 (window-parameters (mode-line-format . none)))))

(use-package embark-consult
  :ensure t
  :after embark consult
  :hook
  (embark-collect-mode . consult-preview-at-point-mode))

(use-package citar-embark
  :after citar embark
  :no-require
  :config (citar-embark-mode))

(defun js/citar-open-doi (citekey)
  "Open the DOI for CITEKEY in a browser."
  (let ((doi (citar-get-value "doi" citekey)))
    (if doi
        (browse-url (concat "https://doi.org/" doi))
      (message "No DOI found for %s" citekey))))

(defun js/citar-open-smart (citekey &optional skip-pdf)
  "Open CITEKEY: existing PDF if available, else DOI, else URL.
With SKIP-PDF, skip local PDF and go straight to DOI > URL."
  (let* ((files-ht (citar-get-files citekey))
         (file-list (when (hash-table-p files-ht)
                      (let (all) (maphash (lambda (_k v) (setq all (append v all))) files-ht) all)))
         (existing (unless skip-pdf (seq-filter #'file-exists-p file-list)))
         (doi (citar-get-value "doi" citekey))
         (url (citar-get-value "url" citekey)))
    (cond
     (existing (citar-file-open (car existing)))
     (doi (browse-url (concat "https://doi.org/" doi)))
     (url (browse-url url))
     (t (message "No PDF, DOI, or URL found for %s" citekey)))))

(setq citar-at-point-function 'js/citar-open-smart)

(with-eval-after-load 'citar-embark
  (keymap-set citar-embark-citation-map "o" #'citar-open-files)
  (keymap-set citar-embark-citation-map "d" #'js/citar-open-doi))

(advice-add 'citar-file--parse-file-field :around
            (lambda (orig &rest args)
              (let ((inhibit-message t))
                (apply orig args))))
;; claude-code-ide
;; [[https://github.com/manzaltu/claude-code-ide.el][claude-code-ide.el]] — installed via =package-vc=, autoloaded. There is no =use-package= block. The public config is the =jc= key-chord under =**** key-chord= and the blocks in this heading; private.org holds the MCP server port and the org tools.

;; By default claude-code-ide opens an ediff session for every edit Claude makes. Under i3 that rearranges windows and steals focus from the active window. Render diffs in the Claude terminal buffer instead.

(with-eval-after-load 'claude-code-ide
  (setq claude-code-ide-use-ide-diff nil))

;; Belt-and-suspenders for the case where ide-diff is ever re-enabled: claude-code-ide hardcodes =ediff-window-setup-function= to the plain (single-frame) setup immediately before calling =ediff-buffers=, which overrides the Claude window. This =:before= advice runs after that =setq= but before ediff reads the variable, forcing a separate frame. See [[https://github.com/manzaltu/claude-code-ide.el/issues][upstream issues]].

(advice-add 'ediff-buffers :before
            (lambda (&rest _)
              (setq ediff-window-setup-function 'ediff-setup-windows-multiframe)))

;; The package's MCP HTTP server signals =json-rpc-error= for an unknown method, an unknown tool, or a missing tool argument, but the package never declares that error symbol. An undeclared symbol has no error conditions, so the package's =error= handler does not catch the signal. The signal then leaves the process filter: Emacs prints "error in process filter: peculiar error: -32601" in the echo area, and the client gets no reply. Claude Code sends =server/discover= when it connects, so each connection from a Claude session triggers the fault.

;; The block below declares the symbol without the =error= parent, so that the package's own handler does not reduce the error to code -32603 with a null id. The advice replies with the code that the package signaled and with the id of the request. To revert the advice, evaluate =(advice-remove 'claude-code-ide-mcp-http-server--handle-post #'js/claude-code-ide-mcp-reply-rpc-error)=. Test: [[shell:/home/jeszyman/repos/emacs/scripts/test-mcp-rpc-error-reply.sh][test-mcp-rpc-error-reply.sh]].

;; - [2026-11-04 Wed] The MCP server now answers unknown methods and invalid tool calls with a JSON-RPC error, so =server/discover= no longer prints "peculiar error" in the echo area.

;; #+name: claude-code-ide-mcp-rpc-error

(put 'json-rpc-error 'error-conditions '(json-rpc-error))
(put 'json-rpc-error 'error-message "JSON-RPC error")

;; Answer a json-rpc-error signal as a JSON-RPC error reply to the same request
(defun js/claude-code-ide-mcp-reply-rpc-error (orig request)
  "Call ORIG on REQUEST and send any `json-rpc-error' to the client as a reply."
  (condition-case err
      (funcall orig request)
    (json-rpc-error
     (claude-code-ide-mcp-http-server--send-json-error
      request
      (alist-get 'id (json-parse-string (ws-body request) :object-type 'alist))
      (nth 1 err)
      (nth 2 err)))))

(with-eval-after-load 'claude-code-ide-mcp-http-server
  (advice-add 'claude-code-ide-mcp-http-server--handle-post
              :around #'js/claude-code-ide-mcp-reply-rpc-error))
;; Conda
;; - https://github.com/necaris/conda.el

;; M-x conda-env-activate

;; Remove everything and evaluate this clean version:
(use-package conda
  :ensure t
  :init
  (setq conda-anaconda-home (expand-file-name "~/miniconda3"))
  (setq conda-env-home-directory (expand-file-name "~/miniconda3"))
  :config
  ;; Tell conda to be quiet
  (setenv "CONDA_VERBOSITY" "0")

  ;; Initialize shells
  (conda-env-initialize-interactive-shells)
  (conda-env-initialize-eshell)

  ;; DO NOT enable autoactivate
  (conda-env-autoactivate-mode -1))

;; Silence the elisp-level messages
(with-eval-after-load 'conda
  (defun conda--message (&rest _args)
    "Suppress all conda messages."
    nil))
(defun my/ess-use-conda-r ()
  "Set `inferior-ess-r-program` to Conda's R if a Conda env is active."
  (when (and (boundp 'conda-env-current-path)
             conda-env-current-path
             (file-exists-p (expand-file-name "bin/R" conda-env-current-path)))
    (setq inferior-ess-r-program
          (expand-file-name "bin/R" conda-env-current-path))))

(with-eval-after-load 'ess-r-mode
  (add-hook 'ess-r-mode-hook #'my/ess-use-conda-r))
;; Corfu

;; Corfu for completion UI
(use-package corfu
  :ensure t
  :init
  (global-corfu-mode) ;; Enable globally
  :custom
  (corfu-auto t)               ;; Enable auto completion
  (corfu-auto-prefix 2)        ;; Start completing after typing 2 characters
  (corfu-auto-delay 1.0)       ;; Delay before suggestions pop up
  :config
  ;; Free up keybindings for `completion-at-point`
  (with-eval-after-load 'flyspell
    (define-key flyspell-mode-map (kbd "C-M-i") nil)
    (define-key flyspell-mode-map (kbd "M-TAB") nil)
    (define-key flyspell-mode-map (kbd "C-.") nil)
    (define-key flyspell-mode-map (kbd "C-;") nil))
  (global-set-key (kbd "M-TAB") #'completion-at-point)) ;; Bind `M-TAB` globally
;; Documentation popup beside the selected corfu candidate (ships with corfu)
(use-package corfu-popupinfo
  :ensure nil
  :after corfu
  :custom
  (corfu-popupinfo-delay '(0.25 . 0.1))
  :config
  (corfu-popupinfo-mode 1))

;; TAB completes at point when the line is already indented; org-mode keeps
;; its own TAB binding for visibility cycling
(setq-default tab-always-indent 'complete)
;; Hide M-x commands irrelevant to the current mode
(use-package emacs
  :custom
  (read-extended-command-predicate #'command-completion-default-include-p))
;; Cape
;; [[https://github.com/minad/cape][github: minad/cape]]

(use-package cape
  :ensure t
  :after corfu
  :init
  ;; cape-dabbrev is wrapped to drop star-prefixed candidates (**, **word, ...).
  ;; Since * has symbol syntax, dabbrev emits such tokens, and they pollute
  ;; completion when typing org heading stars.
  (add-hook 'completion-at-point-functions
            (cape-capf-predicate
             #'cape-dabbrev
             (lambda (cand) (not (string-prefix-p "*" cand)))))
  (add-hook 'completion-at-point-functions #'cape-file)
  (add-hook 'completion-at-point-functions #'cape-dict)
  (add-hook 'completion-at-point-functions #'cape-tex))
;; Dabbrev

;; Dynamic abbreviation completion
(use-package dabbrev
  :ensure nil
  :config
  (setq dabbrev-case-fold-search t) ;; Case-insensitive search
  (setq dabbrev-upcase-means-case-search t)) ;; Respect case for uppercase words
;; Eglot

(use-package eglot
  :ensure t
  :init
  ;; *-base-mode hooks cover both the classic and the tree-sitter modes
  (add-hook 'sh-base-mode-hook 'eglot-ensure)
  (add-hook 'ess-r-mode-hook 'eglot-ensure)
  (add-hook 'python-base-mode-hook 'eglot-ensure)
  :config
  (setq eglot-autoshutdown t)
  (setq eglot-sync-connect 0)
  ;; Do not log every JSON-RPC event to the *EGLOT events* buffer
  (setq eglot-events-buffer-config '(:size 0 :format full))
  (add-to-list 'eglot-server-programs '((sh-mode bash-ts-mode) . ("bash-language-server" "start")))
  (add-to-list 'eglot-server-programs '((python-mode python-ts-mode) . ("pylsp")))
  (add-to-list 'eglot-server-programs '(ess-r-mode . ("R" "--slave" "-e" "languageserver::run()"))))

(with-eval-after-load 'eglot
  (define-key eglot-mode-map (kbd "C-c <tab>") #'company-complete))
;; eglot example
(add-to-list 'eglot-server-programs
             '((yaml-mode yaml-ts-mode) . ("yaml-language-server" "--stdio")))
;; Elpy

;; - Prereqs: conda activate base; pip install python-lsp-server[all]
;; - Config does: enables Elpy in python-mode, sets PATH/exec-path to miniconda, WORKON_HOME to ~/miniconda3/envs, forces Elpy RPC python, swaps Flymake → Flycheck, adds ESS-style keys (C-c C-n step, C-c C-b buffer), opens *Python* in new frame.
;; - Workflow: activate env (basecamp etc.), open .py file, Elpy starts, use keybindings to send code, Flycheck handles linting.
;; - Checks: PATH includes miniconda3/bin, elpy-rpc-python-command points to miniconda3/bin/python, Flycheck installed, conda info --envs shows envs.
;; - References: Elpy docs (editing, IDE/REPL, virtual envs), Emacs StackExchange thread on conda conflicts.

;; -------------------------------------------------------------------
;; Elpy — Python IDE inside Emacs
;;
;; Requirements (one-time, in shell):
;;   conda activate base
;;   pip install 'python-lsp-server[all]'
;;
;; This config:
;;   - Enables Elpy automatically in python-mode
;;   - Puts miniconda on PATH and sets WORKON_HOME
;;   - Uses Flycheck instead of Flymake
;;   - Adds ESS-style keybindings for consistency
;;   - Opens Python shell in a new frame when sending code
;; -------------------------------------------------------------------

(use-package elpy
  :init
  ;; Ensure Elpy starts when python-mode or python-ts-mode starts
  ;; Using advice so elpy-enable runs *before* the mode setup
  (advice-add 'python-mode :before #'elpy-enable)
  (advice-add 'python-ts-mode :before #'elpy-enable)
  ;; elpy-enable only hooks python-mode-hook; cover the tree-sitter mode too
  (add-hook 'python-ts-mode-hook #'elpy-mode)

  ;; --- Environment setup ---
  ;; Put miniconda bin first on PATH (for `python`, `pip`, etc.)
  (setenv "PATH" (concat (expand-file-name "~/miniconda3/bin") ":" (getenv "PATH")))
  ;; Add same path to exec-path so Emacs subprocesses (compilation, shell, etc.) see it
  (setq exec-path (append (list (expand-file-name "~/miniconda3/bin")) exec-path))

  ;; Tell Elpy where your conda/virtualenv environments live
  (setenv "WORKON_HOME" (expand-file-name "~/miniconda3/envs"))

  ;; RPC backend: force Elpy to use miniconda’s python
  (setq elpy-rpc-python-command (expand-file-name "~/miniconda3/bin/python"))

  ;; Ensure Python processes use UTF-8 encoding
  (add-to-list 'process-coding-system-alist '("python" . (utf-8 . utf-8)))

  :config
  ;; --- Keybindings ---
  ;; Match ESS and essh style: send statement or buffer
  (define-key elpy-mode-map (kbd "C-c C-n") #'elpy-shell-send-statement-and-step)
  (define-key elpy-mode-map (kbd "C-c C-b") #'elpy-shell-send-buffer)

  ;; --- Python shell in new frame ---
  ;; Function to pop up *Python* buffer in a separate frame
  (defun my-elpy-shell-display-buffer-in-new-frame (buffer alist)
    "Display the Python shell BUFFER in a new frame."
    (let ((display-buffer-alist '(("*Python*" display-buffer-pop-up-frame))))
      (display-buffer buffer alist)))

  ;; Wrap elpy’s send-statement-and-step so Python shell opens in new frame
  (advice-add 'elpy-shell-send-statement-and-step :around
              (lambda (orig-fun &rest args)
                (let ((display-buffer-alist
                       '(("*Python*" . (my-elpy-shell-display-buffer-in-new-frame)))))
                  (apply orig-fun args))))

  ;; --- Error checking ---
  ;; Replace Flymake with Flycheck if available (more features, async)
  (when (require 'flycheck nil t)
    (setq elpy-modules (delq 'elpy-module-flymake elpy-modules))
    (add-hook 'elpy-mode-hook #'flycheck-mode)))
;; ESS

;; - Session prompt behavior: ESS only asks "which R session?" once per interactive REPL
;;   window (zero times if the session was launched directly via e.g. =R= or =julia=).
;;   Subsequent evals in the same ESS window reuse that session silently. Potentially
;;   replicable for =ESSshell= (shell REPL) — investigate whether the same
;;   =ess-ask-for-ess-directory= / process-association mechanism applies there.
;; - no python support- https://github.com/emacs-ess/ESS/issues/910
;; - ess-remote to docker R
;; https://www.reddit.com/r/emacs/comments/op4fcm/send_command_to_vterm_and_execute_it/
;; - My ESS config
;; - for ESS- https://github.com/emacs-ess/ESS/issues/144
;; - Emacs Speaks Statistics (ess)
;;   - https://github.com/emacs-ess/ESS
;;   - https://ess.r-project.org/
;;   - [[http://ess.r-project.org/Manual/ess.html][documentation]]
;; - ess docker solutions
;;   - https://gtown-ds.netlify.app/2017/08/16/docker-emacs/
;; - http://ess.r-project.org/Manual/ess.html#Activating-and-Loading-ESS
;; - cite:rossini2016
;; - https://stat.ethz.ch/pipermail/ess-help/2010-January/005822.html
;; - https://github.com/emacs-lsp/lsp-mode/issues/1383

(use-package ess
  :ensure t
  :init
  (setq ess-ask-for-ess-directory nil
        ess-help-own-frame 'one
        ess-indent-with-fancy-comments nil
        ess-use-auto-complete t
        ess-use-company t
        inferior-ess-own-frame t
        inferior-ess-r-program (expand-file-name "~/miniconda3/envs/basecamp/bin/R")
        inferior-ess-same-window nil)
  :mode (("/R/.*\\.q\\'"       . ess-r-mode)
         ("\\.[rR]\\'"         . ess-r-mode)
         ("\\.[rR]profile\\'"  . ess-r-mode)
         ("NAMESPACE\\'"       . ess-r-mode)
         ("CITATION\\'"        . ess-r-mode)
         ("\\.[Rr]out"         . R-transcript-mode)
         ("\\.Rd\\'"           . Rd-mode))
  :hook
  (ess-r-mode . (lambda ()
                 (local-set-key (kbd "C-c C-n") #'ess-eval-line-and-step))))

(custom-set-variables
 '(ess-R-font-lock-keywords
   '((ess-R-fl-keyword:modifiers . t)
     (ess-R-fl-keyword:fun-defs . t)
     (ess-R-fl-keyword:keywords . t)
     (ess-R-fl-keyword:assign-ops . t)
     (ess-R-fl-keyword:constants . t)
     (ess-fl-keyword:fun-calls . t)
     (ess-fl-keyword:numbers . t)
     (ess-fl-keyword:operators . t)
     (ess-fl-keyword:delimiters . t)
     (ess-fl-keyword:= . t)
     (ess-R-fl-keyword:F&T . t)
     (ess-R-fl-keyword:%op% . t))))
;; exec-path-from-shell
;; - Ensures parts of Emacs inherit shell PATH when Emacs is runnng as a daemon

;; -----------------------------------------------------------------------------
;; Shell environment integration
;; -----------------------------------------------------------------------------
;; GUI Emacs doesn't inherit shell environment variables since it's not
;; launched from an interactive shell. exec-path-from-shell fixes this by
;; spawning a shell and importing specified variables.
;;
;; Variables imported:
;;   - PATH, MANPATH (defaults)
;;   - TEXINPUTS: LaTeX package search path (for ~/repos/latex/sty)
;; -----------------------------------------------------------------------------
(use-package exec-path-from-shell
  :ensure t
  :config
  ;; Login shell only ("-l"), NOT interactive ("-i"). With "-i" bash tries to
  ;; grab a controlling terminal, which fails noisily when Emacs runs as a
  ;; daemon: "cannot set terminal process group / no job control / not a
  ;; terminal". "-l" sources the login profile and is enough for PATH/TEXINPUTS.
  (setq exec-path-from-shell-arguments '("-l"))
  (add-to-list 'exec-path-from-shell-variables "TEXINPUTS")
  (exec-path-from-shell-initialize))
;; expand-region
;; https://github.com/magnars/expand-region.el

(use-package expand-region)
(require 'expand-region)
(global-set-key (kbd "C-=") 'er/expand-region)
;; Use-package

(use-package flycheck
  :hook
  (org-src-mode . my-org-mode-flycheck-hook)
  :config
  (defun my-org-mode-flycheck-hook ()
    (when (derived-mode-p 'prog-mode) ;; Check if it's a programming mode
      (flycheck-mode 1))))
;; Use-package

(use-package gcmh
  :init
  (setq gcmh-idle-delay 'auto
        gcmh-high-cons-threshold (* 128 1024 1024))
  :config
  (gcmh-mode 1))
;; Helm
;; - Helm reference header

(use-package helm
  :config
  ;; C-x b and C-s are bound to consult-buffer and consult-line in the
  ;; consult block; helm is kept for helm-org and helm-org-rifle
  (setq
   helm-completion-style 'emacs
   helm-move-to-line-cycle-in-source nil) ;; allow C-n through different sections

  (defun my/helm-copy-marked-display ()
    "Copy display text of marked Helm candidates to the kill ring and quit.
With no marks, copies the current selection's display text."
    (interactive)
    (with-helm-alive-p
      (let ((strs (with-helm-buffer
                    (if helm-visible-mark-overlays
                        (cl-loop for o in (reverse helm-visible-mark-overlays)
                                 collect (string-trim
                                          (substring-no-properties
                                           (overlay-get o 'string))))
                      (list (string-trim
                             (format "%s" (helm-get-selection nil 'noicon))))))))
        (helm-run-after-exit
         (lambda (sels)
           (kill-new (mapconcat #'identity sels "\n"))
           (prog1 nil
             (message "Copied %d candidate(s) to kill ring" (length sels))))
         strs))))
  (put 'my/helm-copy-marked-display 'helm-only t)
  (define-key helm-map (kbd "C-c C-c") #'my/helm-copy-marked-display))
;; helm-org

(use-package helm-org
  :config
  (global-set-key (kbd "C-c j") 'helm-org-in-buffer-headings)
  (global-set-key (kbd "C-c w") 'helm-org-refile-locations)
  (setq org-outline-path-complete-in-steps 1
	org-refile-allow-creating-parent-nodes 'confirm
	org-refile-targets '((org-agenda-files :maxlevel . 20))
	org-refile-use-outline-path 'file))
  (define-key global-map (kbd "C-c C-j") nil)
  (global-set-key (kbd "C-c C-j") 'helm-org-agenda-files-headings)
  (define-key global-map (kbd "C-$") 'org-mark-ring-goto)
  (global-set-key (kbd "C-c C-j") 'helm-org-agenda-files-headings)
  (setq helm-org-ignore-autosaves t)
  ;; The default (helm) completion style is case-sensitive even with
  ;; helm-case-fold-search 'smart.  Include orderless for multi-word matching.
  (setq helm-org-completion-styles '(orderless basic substring))
  ;; helm-org lists headings only to level 8 by default; deeper task
  ;; headings (e.g. under personal.org Family > child > school year) are
  ;; level 9+.  Match the refile depth above.
  (setq helm-org-headings-max-depth 20)
(global-set-key (kbd "C-c C-j") 'helm-org-agenda-files-headings)

(with-eval-after-load 'org
  (define-key org-mode-map (kbd "C-c C-j") 'helm-org-agenda-files-headings))
;;;; Yiming Chen–style org-refile workflow

;; 1) Targets = all currently opened .org buffers
(defun +org/opened-buffer-files ()
  "Return a list of opened .org files."
  (delq nil
        (mapcar (lambda (b)
                  (let ((f (buffer-file-name b)))
                    (when (and f (string-match-p "\\.org\\'" f)) f)))
                (buffer-list))))

(setq org-refile-targets '((+org/opened-buffer-files :maxlevel . 9)))

;; 2) Use outline path; make it Helm/Ivy friendly (single-step completion)
(setq org-refile-use-outline-path 'file)
(setq org-outline-path-complete-in-steps nil)
(setq org-refile-allow-creating-parent-nodes 'confirm)

;; 3) Cache (big speedup); refresh cache on idle
(setq org-refile-use-cache t)
(run-with-idle-timer
 300 t
 (lambda ()
   (org-refile-cache-clear)
   (ignore-errors (org-refile-get-targets))))

;; 4) “Search” mode: jump to a heading instead of moving current subtree
(defun +org-refile-jump ()
  "Use org-refile with C-u to jump to a heading."
  (interactive)
  (org-refile '(4)))

;; Suggested keys (optional)
;; C-c C-w is org’s default refile; bind jump to C-c j
(defun js/helm-org-nohelm-filter (candidates)
  "Filter :nohelm: tagged headings, org-id link headings, and cal.org from helm-org."
  (cl-remove-if
   (lambda (cand)
     (let ((marker (get-text-property 0 'helm-realvalue cand)))
       (when (markerp marker)
         (with-current-buffer (marker-buffer marker)
           (save-excursion
             (goto-char marker)
             (or (member "nohelm" (org-get-local-tags))
                 (string-match-p "\\[\\[id:" (org-get-heading t t t t))
                 (let ((f (buffer-file-name (buffer-base-buffer))))
                   (and f (string-match-p "/cal\\.org\\'" f)))))))))
   candidates))

(advice-add 'helm-org--get-candidates-in-file :filter-return
            'js/helm-org-nohelm-filter)
;; helm-org-rifle

(use-package helm-org-rifle
    :config
    (setq helm-org-rifle-show-path nil
	  helm-org-rifle-show-full-contents nil)
    (require 'helm)
    (global-set-key (kbd "C-c C-j") 'helm-org-agenda-files-headings))
;; Use-pacakge

(use-package htmlize)
;; Use-package

(use-package ivy
  :diminish)
;; Use-package

(use-package jupyter
  :demand t
  :init
  ;; jupyter lives in the basecamp conda env — add to exec-path so
  ;; ob-jupyter can find the binary at init time.
  ;; Preferred over system jupyter: avoids version conflicts with conda,
  ;; preserves env isolation. See [[file:~/repos/basecamp/basecamp.org][basecamp.org]] for jupyter/ipykernel install.
  (let ((jupyter-dir (expand-file-name "~/miniconda3/envs/basecamp/bin")))
    (unless (member jupyter-dir exec-path)
      (add-to-list 'exec-path jupyter-dir)
      (setenv "PATH" (concat jupyter-dir ":" (getenv "PATH")))))
  :config
  (require 'ob-jupyter)
  (org-babel-jupyter-aliases-from-kernelspecs))
;; key-chord

;;Exit insert mode by pressing j and then j quickly
;; https://stackoverflow.com/questions/10569165/how-to-map-jj-to-esc-in-emacs-evil-mode
(use-package key-chord)
(key-chord-mode 1)
;(use-package key-chord
;  :ensure t)
(key-chord-mode 1)
(setq key-chord-two-keys-delay 0.01)
;;(key-chord-define evil-insert-state-map "jj" 'evil-normal-state)

;; - [[https://github.com/emacsorphanage/key-chord][repo]]

(key-chord-define-global ",." "<>\C-b")

;; <> <> ,.<sf>

(key-chord-define-global "jc"     'claude-code-ide-menu)
(key-chord-define-global "xx"      'shell)
(key-chord-define-global ",,"     'indent-for-comment)
(key-chord-define-global "vv"     'vterm)
(key-chord-define-global "jk" #'completion-at-point)   ; normal text buffers
(key-chord-define-global "xo" 'other-window)
(key-chord-define-global "x1" 'delete-other-windows)
(key-chord-define org-mode-map "cd" 'my-collapse-all-drawers)

(setq key-chord-typing-detection t)
;; Magit
;; https://www.reddit.com/r/emacs/comments/1mq2hww/why_do_i_find_magit_so_hard_to_use/

(use-package magit)
;; marginalia

(use-package marginalia
  ;; Either bind `marginalia-cycle' globally or only in the minibuffer
  :bind (("M-A" . marginalia-cycle)
         :map minibuffer-local-map
         ("M-A" . marginalia-cycle))
  ;; The :init configuration is always executed (Not lazy!)
  :init
  (marginalia-mode)
  :ensure t)
;; mark-whole-word

  ;; https://emacs.stackexchange.com/questions/35069/best-way-to-select-a-word
  (defun mark-whole-word (&optional arg allow-extend)
    "Like `mark-word', but selects whole words and skips over whitespace.
  If you use a negative prefix arg then select words backward.
  Otherwise select them forward.

  If cursor starts in the middle of word then select that whole word.

  If there is whitespace between the initial cursor position and the
  first word (in the selection direction), it is skipped (not selected).

  If the command is repeated or the mark is active, select the next NUM
  words, where NUM is the numeric prefix argument.  (Negative NUM
  selects backward.)"
    (interactive "P\np")
    (let ((num  (prefix-numeric-value arg)))
      (unless (eq last-command this-command)
	(if (natnump num)
	    (skip-syntax-forward "\\s-")
	  (skip-syntax-backward "\\s-")))
      (unless (or (eq last-command this-command)
		  (if (natnump num)
		      (looking-at "\\b")
		    (looking-back "\\b")))
	(if (natnump num)
	    (left-word)
	  (right-word)))
      (mark-word arg allow-extend)))

  (global-set-key (kbd "C-c C-SPC") 'mark-whole-word)
;; markdown-mode
;; Markdown buffers open with markup hidden (bold shows as bold, no =**= or =#= characters) and headings in larger type. =C-c C-x C-m= toggles the markup back on in one buffer. Header scaling is set with =customize-set-variable= after load because its =:set= function rebuilds the heading faces.
;; - [[https://github.com/jrblevin/markdown-mode][markdown-mode on GitHub]]

(use-package markdown-mode
  :config
  (setq-default markdown-hide-markup t)
  (customize-set-variable 'markdown-header-scaling t))
;; Use-package

(use-package native-complete)
;; ob-mermaid
;; Suppress zenuml/core stderr popup on every mermaid eval.

(defun my/ob-mermaid-suppress-zenuml (orig-fn body params)
  (let ((orig-eval (symbol-function 'org-babel-eval)))
    (cl-letf (((symbol-function 'org-babel-eval)
               (lambda (cmd &rest args)
                 (apply orig-eval
                        (concat cmd " 2>/dev/null") args))))
      (funcall orig-fn body params))))
(advice-add 'org-babel-execute:mermaid :around #'my/ob-mermaid-suppress-zenuml)
;; (advice-remove 'org-babel-execute:mermaid #'my/ob-mermaid-suppress-zenuml)
;; Use-package

(add-to-list 'load-path "/usr/local/share/emacs/site-lisp/mu4e")

(use-package mu4e
  :ensure nil  ; installed via system package (maildir-utils)
  :commands mu4e
  :config
  ;; Core.  The local Gmail copy lives on jeff-beast only, so other hosts
  ;; never fetch mail ("true" is a no-op command).
  (setq mu4e-maildir "~/Mail"
        mu4e-get-mail-command (if (string= (system-name) "jeff-beast") "mbsync -a" "true")
        mu4e-mu-binary "/usr/local/bin/mu"
        mu4e-update-interval (and (string= (system-name) "jeff-beast") 300)
        mu4e-index-update-in-background t
        mu4e-hide-index-messages t)

  ;; Identity
  (setq user-full-name "Jeff Szymanski"
        user-mail-address "jeszyman@gmail.com"
        mu4e-compose-reply-to-address "jeszyman@gmail.com")

  ;; Gmail folders
  (setq mu4e-sent-folder   "/gmail/[Gmail]/Sent Mail"
        mu4e-drafts-folder "/gmail/[Gmail]/Drafts"
        mu4e-trash-folder  "/gmail/[Gmail]/Trash"
        mu4e-refile-folder "/gmail/[Gmail]/All Mail")

  ;; Gmail handles sent via IMAP — don't duplicate
  (setq mu4e-sent-messages-behavior 'delete)

  ;; Maildir shortcuts
  (setq mu4e-maildir-shortcuts
        '((:maildir "/gmail/INBOX"             :key ?i)
          (:maildir "/gmail/mayo"              :key ?m)
          (:maildir "/gmail/[Gmail]/Sent Mail" :key ?s)
          (:maildir "/gmail/[Gmail]/Trash"     :key ?t)))

  ;; Send via msmtp
  (setq sendmail-program "/usr/bin/msmtp"
        send-mail-function 'sendmail-send-it
        message-send-mail-function 'sendmail-send-it
        message-sendmail-f-is-evil t
        message-sendmail-extra-arguments '("--read-envelope-from"))

  ;; UI
  (setq mu4e-view-show-images t
        mu4e-view-show-addresses t
        mu4e-headers-date-format "%Y-%m-%d"
        mu4e-use-fancy-chars t)

  ;; Threading
  (setq mu4e-headers-threading t
        mu4e-headers-thread-folding t
        mu4e-headers-include-related t)

  ;; Org integration
  (require 'org-mu4e))
;; Thread folding keybindings

(with-eval-after-load 'mu4e
  (define-key mu4e-headers-mode-map (kbd "z a") #'mu4e-thread-fold-all)
  (define-key mu4e-headers-mode-map (kbd "z n") #'mu4e-thread-unfold-all)
  (define-key mu4e-headers-mode-map (kbd "z t") #'mu4e-thread-fold-toggle))
;; Immediate refile (archive)

(with-eval-after-load 'mu4e
  (defun js/mu4e-refile-now ()
    "Refile message at point immediately."
    (interactive)
    (mu4e-headers-mark-for-refile)
    (mu4e-mark-execute-all 'no-confirmation)
    (delete-other-windows))

  (defun js/mu4e-refile-thread-now ()
    "Refile entire thread at point immediately."
    (interactive)
    (mu4e-headers-mark-thread-using-markpair '(refile) t)
    (mu4e-mark-execute-all 'no-confirmation)
    (delete-other-windows))

  (define-key mu4e-headers-mode-map (kbd "r") #'js/mu4e-refile-now)
  (define-key mu4e-headers-mode-map (kbd "T") #'js/mu4e-refile-thread-now))
;; Org thread link storage

(with-eval-after-load 'mu4e
  (defun js/mu4e-org-store-thread-link ()
    "Store an org link to the mu4e thread at point using msgid query."
    (when (and (derived-mode-p 'mu4e-headers-mode 'mu4e-view-mode)
               (mu4e-message-at-point t))
      (let* ((msg (mu4e-message-at-point))
             (msgid (mu4e-message-field msg :message-id))
             (refs (mu4e-message-field msg :references))
             (oldest-id (if refs (car refs) msgid))
             (subject (mu4e-message-field msg :subject))
             (clean-subject (replace-regexp-in-string "^\\(Re\\|Fw\\|Fwd\\): *" "" subject t))
             (link (concat "mu4e:query:msgid:" oldest-id))
             (desc (concat clean-subject " thread")))
        (org-link-store-props :type "mu4e" :link link :description desc)
        link)))
  (org-link-set-parameters "mu4e" :store #'js/mu4e-org-store-thread-link))
;; Display buffer rules

(with-eval-after-load 'mu4e
  (add-to-list 'display-buffer-alist
               '("\\*mu4e-headers\\*" (display-buffer-pop-up-frame))))
;; Silence minibuffer tips

(with-eval-after-load 'mu4e
  (advice-add 'mu4e~main-tip :override #'ignore))
;; Transient

(with-eval-after-load 'mu4e
  (transient-define-prefix js/mu4e-transient ()
    "mu4e actions"
    [["Message"
      ("R" "Reply" mu4e-compose-reply)
      ("F" "Forward" mu4e-compose-forward)
      ("C" "Compose new" mu4e-compose-new)]
     ["Archive"
      ("r" "Archive message" js/mu4e-refile-now)
      ("T" "Archive thread" js/mu4e-refile-thread-now)]
     ["Mark"
      ("d" "Trash" mu4e-headers-mark-for-trash)
      ("D" "Delete" mu4e-headers-mark-for-delete)
      ("!" "Flag" mu4e-headers-mark-for-flag)
      ("x" "Execute marks" mu4e-mark-execute-all)]
     ["Thread"
      ("z a" "Fold all" mu4e-thread-fold-all)
      ("z n" "Unfold all" mu4e-thread-unfold-all)
      ("z t" "Toggle fold" mu4e-thread-fold-toggle)]
     ["Navigate"
      ("s" "Search" mu4e-headers-search)
      ("g" "Refresh" mu4e-headers-rerun-search)
      ("j" "Jump to maildir" mu4e~headers-jump-to-maildir)
      ("l" "Store org link" org-store-link)]])
  (define-key mu4e-headers-mode-map (kbd "?") #'js/mu4e-transient))
;; Use-package

(use-package openwith
  :config
  (setq openwith-associations
        '(("\\.\\(pdf\\|docx\\|xlsx\\|pptx\\|svg\\|png\\|jpg\\|mp4\\)\\'" "xdg-open" (file))))
  (openwith-mode t))
;; orderless

(use-package orderless
  :init
  ;; Configure a custom style dispatcher (see the Consult wiki)
  ;; (setq orderless-style-dispatchers '(+orderless-dispatch)
  ;;       orderless-component-separator #'orderless-escapable-split-on-space)
  (setq completion-styles '(orderless basic)
        completion-category-defaults nil
        completion-category-overrides '((file (styles partial-completion))))
  :config
  ;; Literal and regexp matching only; skips the slower initialism and
  ;; flex styles
  (setq orderless-matching-styles '(orderless-literal orderless-regexp)))
;; org-edna
;; - The property =:TRIGGER: self todo!("TODO")= returns a heading that has no date to TODO each time it is marked DONE, and =:LOGGING: DONE(!)= keeps the date of each completion in the LOGBOOK. Two completions on a scratch copy were both logged [2026-12-18 Fri]. Morning mobility in personal.org uses the pair.

(use-package org-edna
  :ensure t
  :config
  ;; Goal headings carry no TODO keyword until they are marked DONE.
  ;; The default (todo) runs a :TRIGGER: only when the heading leaves a
  ;; TODO keyword, so a trigger on a goal would never run.
  (setq org-edna-from-todo-states 'not-done)
  (org-edna-mode 1))

(defun org-edna-action/deadline-repeat! (_last-entry repeater)
  "Set the target heading's DEADLINE to today with REPEATER.

Edna Syntax: deadline-repeat!(\"REPEATER\")

REPEATER is an Org repeater cookie such as \".+3m\".  The stock
`deadline!' action writes a plain date and cannot add a repeater.
Used to start a recurring task when the heading it waits on is
marked DONE, e.g.
:TRIGGER: ids(\"UUID\") deadline-repeat!(\".+3m\")"
  (org--deadline-or-schedule
   nil 'deadline
   (format-time-string (concat "<%Y-%m-%d %a " repeater ">"))))
;; org-glossary
;; [[https://github.com/tecosaur/org-glossary][github: tecosaur/org-glossary]]
;; - org-cite-style management of glossary/acronyms/index terms: defined under a =* Acronyms= description list per document, referenced in prose, expanded on export.
;; - Auto-detects terms in body text; headings are excluded by default (=org-glossary-autodetect-in-headings= is nil), so heading text stays literal for forced short forms.
;; - Default export does its own "long (short)" first-use expansion, so no LaTeX package is required. The LaTeX =acronym= package is kept loaded as a manual backup for edge cases; see [[id:12e76db8-fe85-4ed3-b88e-7aff3b931daf][Emacs LaTeX setup]] in latex.org.
;; - ~org-glossary-mode~ turns on in every file-visiting org buffer from an idle timer that ~js/org-glossary-mode-maybe~ sets on ~org-mode-hook~, except basenames listed in ~js/org-glossary-exclude-files~ (cal.org); a failure only logs a message. Export works without the minor mode.
;; - [2026-10-05 Mon] An empty nested =*** Glossary= under career.org's =** Acronyms= made ~org-glossary-mode~ raise =args-out-of-range=, which aborted ~org-mode-hook~ before font-lock was enabled, so org buffers lost syntax highlighting on open and on auto-revert. ~jg/org-glossary-mode-maybe~ now wraps the call in ~with-demoted-errors~; the empty heading was deleted; regression test =tests/org-glossary-hook-test.el= (block below).
;; - [2026-10-05 Mon] CPU profile of one revert plus full ~font-lock-ensure~ of career.org in the daemon, glossary mode on: 4.9 s (one run). ~org-glossary--fontify-find-next~ took 1138 samples, 30% of the profile, mostly in recursive ~org-glossary--within-definition-p~. Earlier the same day, a revert and tangle of emacs.org and a revert of career.org each held the daemon at 100% CPU for over 2 minutes. This profile does not reproduce that because glossary was not the slow step: a later profile found ~org-table-widget-mode~ spending 99.1% of a 670 s career.org revert measuring cell widths (see [[id:43dc6823-b58d-4d2e-bb5f-c1e904476b68][org-table-widget]]).
;; - [2026-10-05 Mon] A C-g during a slow career.org revert (11:07) left the buffer unfontified again: a quit is not an error, so ~with-demoted-errors~ did not catch it, and it stopped ~org-mode-hook~ before font-lock. ~jg/org-glossary-mode-maybe~ now schedules the mode on a 0.5 s idle timer instead of enabling it inside the hook; test ~jg/org-glossary-quit-keeps-font-lock~. The slow step was ~org-table-widget-mode~ (see [[id:43dc6823-b58d-4d2e-bb5f-c1e904476b68][org-table-widget]]).
;; - [2026-10-20 Tue] A subtree export (the batch export program run on one heading) never finished with org-glossary loaded: its term collection scans the whole file with ~org-element-cache-map~ while the export copy is still narrowed to the subtree, and in Org 9.7.11 that scan restarts its traversal at the narrowed end forever (979,196 restarts in 90 s, point one character past the subtree end). Whole-file exports never hit it. Advice that widens the buffer around ~org-glossary--get-terms-cached~ and ~org-glossary--strip-headings~ fixes it: a 40-line heading then exports in 12.6 s against 2.5 s without org-glossary (one run each). The same glossary block sets the HTML templates that link only a term's first use; it loads only for a heading holding a =#+print_glossary:= keyword (emacs.org line ~2272, committed 0c94f71).
;; - [2026-12-22 Tue] In the live personal.org buffer, ~org-glossary-mode~ was on but ~org-glossary--term-matcher~ was nil, so every ~org-table-align~ stopped in ~org-glossary--term-search-forward~ with =(wrong-type-argument arrayp nil)=, and the personal review's dashboard tables came out missing rows. Turning the mode off and on in that buffer rebuilt the matcher and cured it. What left the matcher empty was not found.
;; - [2027-01-01 Fri] The same empty matcher in the live spatial-rads.org buffer stopped font-lock at the glossary keyword on each redraw: the inline marks, whose keywords come after it, showed no face, typing lagged, and 966 of the 1,000 lines in =*Messages*= were this error. The buffer held the list of term sources but no terms, which is the state a quit or an error during the term scan of ~org-glossary-mode~ leaves; which of the two happened is not known. ~org-glossary-update-terms~ in the buffer cured it (2.5 s, 204 terms). ~js/org-glossary--fontify-needs-matcher~ now makes the keyword find nothing while the matcher is missing and schedules one rebuild; test ~js/org-glossary-missing-matcher-keeps-font-lock~. On 2027-01-01 the matcher was missing in eight buffers on jeff-pad, two of them indirect buffers (=spatial-rads.org::Results=, =science.org::Project Map=), and in one on jeff-beast. An indirect buffer takes its base buffer's terms in the rebuild; test ~js/org-glossary-rebuild-takes-base-matcher~.
;; - [2027-01-01 Fri] Typing in the Results view of spatial-rads.org (1.1 MB) lagged because org-ref's glossary feature parsed the buffer for each =gls= and =Gls= link whenever the link's line was colored. Coloring one line took 3.0 s (mean of 5 runs) with org-ref's lookup on, and 15 ms (mean of 20 runs, a line with 2 glossary links) with it off. ~js/org-ref-glossary-no-lookup~ removes the lookup when org-ref loads; test ~js/org-ref-glossary-link-has-no-lookup~.

(use-package org-glossary
  :after org
  :vc (:url "https://github.com/tecosaur/org-glossary" :vc-backend Git :rev :newest))

(setq org-glossary-toplevel-only nil) ; scan Glossary/Acronyms/Index/Text-Subst headings at any level. nil is safe only while no scanned file has an EMPTY such heading, since an empty one crashes collection with args-out-of-range. The Sci-Repo template scaffold heading was renamed Glossary to Terminology to keep it empty-safe. Caveat: nil also strips any non-glossary heading literally named Index/Acronyms from that file's own export (emseq.org has snakemake Index sections).

;; Fix org-glossary's factorial dependency registration (2026-06-26). Upstream
;; org-glossary--register-buffer-dependencies threaded a per-PATH already-seen
;; list, enumerating every simple PATH in the dependency graph — O(N!) when N
;; global-terms files mutually depend (global-terms applies to every buffer, so
;; the graph is complete), which hung Emacs at startup. A global visited set
;; makes it O(N + edges). Keep org-glossary-global-terms (work.org) pointed at
;; files that actually define top-level * Glossary/* Acronyms sections.
(with-eval-after-load 'org-glossary
  (defun org-glossary--register-buffer-dependencies (&optional path-spec visited)
    "Watch all definition dependencies of PATH-SPEC for updates.
Patched: VISITED is a global hash-set of already-processed path-specs."
    (let* ((path-spec (or path-spec (org-glossary--complete-path-spec)))
           (visited (or visited (make-hash-table :test #'equal))))
      (puthash path-spec t visited)
      (let* ((term-cache (cdr (assoc path-spec org-glossary--terms-cache)))
             (included (plist-get term-cache :included))
             (extras (mapcar #'org-glossary--parse-include-value
                             (plist-get term-cache :extra-term-sources))))
        (org-glossary--deregister-buffer-dependencies path-spec)
        (dolist (dep-pspec (delete path-spec (nconc extras included)))
          (if-let ((dep-files (assoc dep-pspec org-glossary--path-dependencies)))
              (unless (member path-spec dep-files)
                (push path-spec (cdr dep-files)))
            (push (list dep-pspec path-spec) org-glossary--path-dependencies))
          (unless (gethash dep-pspec visited)
            (org-glossary--register-buffer-dependencies dep-pspec visited)))))))

;; Auto-enable org-glossary-mode, EXCEPT in files where its interactive
;; (jit-lock) term fontification wedges Emacs. cal.org (auto-generated ical2org
;; calendar) is the known offender — its repetitive content hangs fontification,
;; while normal large prose is fine (career.org, 1.1 MB, works). The factorial
;; startup hang is separately fixed by the override above. Add basenames to the
;; exclude list as you find others.
(defvar js/org-glossary-exclude-files '("cal.org")
  "Basenames of org files where `org-glossary-mode' must NOT auto-enable.")
(defun js/org-glossary-mode-maybe ()
  "Schedule `org-glossary-mode' for this buffer unless its file is in `js/org-glossary-exclude-files'.
The mode is enabled from an idle timer after `org-mode-hook' returns, so an
error, a slow term scan, or a C-g during the enable cannot stop the rest of the
hook (including `global-font-lock-mode-enable-in-buffer')."
  (when (and buffer-file-name
             (not (member (file-name-nondirectory buffer-file-name)
                          js/org-glossary-exclude-files)))
    ;; The buffer travels as a timer argument, not a closure variable: this
    ;; file loads without lexical-binding, so a captured `buf' is void when the
    ;; timer fires ("Error running timer: (void-variable buf)", 2026-10-22).
    (run-with-idle-timer 0.5 nil #'js/org-glossary-mode-enable (current-buffer))))
(defun js/org-glossary-mode-enable (buf)
  "Enable `org-glossary-mode' in BUF when it is still a live org buffer."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (and (derived-mode-p 'org-mode)
                 (not (bound-and-true-p org-glossary-mode)))
        (with-demoted-errors "org-glossary-mode failed: %S"
          (org-glossary-mode 1))))))
;; org-glossary-mode installs its font-lock keyword before it scans for terms,
;; so a quit or an error during the scan leaves the mode on with no term
;; matcher. The keyword then stops fontification of the buffer in
;; `org-glossary--term-search-forward' with (wrong-type-argument arrayp nil).
;; No keyword after it is applied, and each redraw raises the error again.
;; With no matcher the keyword finds nothing, and the term scan runs once more
;; from an idle timer.
;; To remove: (advice-remove 'org-glossary--fontify-find-next #'js/org-glossary--fontify-needs-matcher)
(defvar-local js/org-glossary--rebuild-scheduled nil
  "Non-nil once a rebuild of this buffer's missing term matcher was scheduled.")
(defun js/org-glossary--rebuild-matcher (buf)
  "Give BUF a term matcher when `org-glossary-mode' is on without one.
A file's buffer scans for terms again. An indirect buffer takes the terms of
its base buffer, as it did when it was cloned."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (and (bound-and-true-p org-glossary-mode)
                 (null org-glossary--term-matcher))
        (with-demoted-errors "org-glossary rebuild failed: %S"
          (let ((base (buffer-base-buffer)))
            (if (not base)
                (org-glossary-update-terms)
              (js/org-glossary--rebuild-matcher base)
              (dolist (var '(org-glossary--extra-term-sources
                             org-glossary--terms
                             org-glossary--term-matcher
                             org-glossary--quicklookup-cache
                             org-glossary--help-echo-cache
                             org-glossary--fontified-snippet-cache))
                (set var (buffer-local-value var base)))
              (when org-glossary--term-matcher
                (org-with-wide-buffer (font-lock-flush))))))))))
(defun js/org-glossary--fontify-needs-matcher (orig &rest args)
  "Call ORIG only when the buffer has a term matcher; otherwise find nothing.
The first call without a matcher schedules one rebuild of it."
  (if org-glossary--term-matcher
      (apply orig args)
    (unless js/org-glossary--rebuild-scheduled
      (setq js/org-glossary--rebuild-scheduled t)
      (run-with-idle-timer 1 nil #'js/org-glossary--rebuild-matcher (current-buffer)))
    nil))
(with-eval-after-load 'org-glossary
  (advice-add 'org-glossary--fontify-find-next :around #'js/org-glossary--fontify-needs-matcher))

;; org-ref, the citation package, loads org-ref-glossary, which registers the
;; glossary link types a second time (gls, Gls, glspl, and Glspl, with glsdesc,
;; glssymbol, and glslink of its own) and gives each one the activate function
;; `or-activate-glossary'. Font-lock calls that function for every such link
;; each time the link's line is colored, and the function parses the buffer to
;; look the entry up in org-ref's own glossary format. Our terms are defined
;; for org-glossary, so the lookup finds nothing, caches nothing, and parses
;; the buffer again at the next coloring. The function below removes the
;; lookup from those link types.
;; The org-ref of 2024-06-02 (on jeff-beast) does the same lookup in the
;; link's face function, `org-ref-glossary-face-fn', and skips it when
;; `org-ref-activate-glossary-links' is nil. The org-ref of 2025-12-06 (on
;; jeff-pad) no longer reads that variable. The function sets both.
;; Undo for one type: (org-link-set-parameters "gls" :activate-func #'or-activate-glossary)
(defvar org-ref-activate-glossary-links)

(defun js/org-ref-glossary-no-lookup ()
  "Stop org-ref from looking up the entry of each glossary link.
Return the link types whose activate function was removed."
  (setq org-ref-activate-glossary-links nil)
  (let (types)
    (dolist (entry org-link-parameters)
      (when (eq (plist-get (cdr entry) :activate-func) 'or-activate-glossary)
        (org-link-set-parameters (car entry) :activate-func nil)
        (push (car entry) types)))
    types))

(with-eval-after-load 'org-ref-glossary
  (js/org-ref-glossary-no-lookup))
;; Auto-enable ON (2026-07-24). The factorial startup hang is fixed by the
;; override above, so org-glossary-mode is enabled in every org buffer via this
;; hook. Caveat: org-alert force-opens all agenda files at startup, so many large
;; buffers pay the per-buffer parse/fontify cost at once (career.org ~2.3s cold,
;; then cached) — a one-time startup lag, not a hang. cal.org is excluded because
;; its calendar content wedges jit-lock fontification outright; add other heavy
;; basenames to js/org-glossary-exclude-files as you find them.
(add-hook 'org-mode-hook #'js/org-glossary-mode-maybe)

;; Show org-glossary term definitions in the echo area when point idles on
;; a term. org-glossary attaches the definition as a help-echo text
;; property; help-at-pt surfaces it in the minibuffer (no eldoc or
;; org-eldoc dependency, neither of which is wired for org here).
(setq help-at-pt-display-when-idle t)
(help-at-pt-set-timer)

;; Stop flyspell from flagging org-glossary-defined terms such as the
;; acronym MSI. A flyspell overlay's help-echo ("mouse-2: correct word at
;; point") shadows org-glossary's text-property help-echo at the same
;; position, so the definition never reaches the minibuffer. Returning
;; non-nil from flyspell-incorrect-hook suppresses the overlay for any
;; term org-glossary already knows.
(defun js/flyspell-skip-glossary-terms (beg end _poss)
  "Return non-nil so flyspell does NOT flag an org-glossary-defined term."
  (and (bound-and-true-p org-glossary-mode)
       (fboundp 'org-glossary--quicklookup)
       (org-glossary--quicklookup (buffer-substring-no-properties beg end))
       t))
(add-hook 'flyspell-incorrect-hook #'js/flyspell-skip-glossary-terms)
;; org-include-inline
;; [[https://github.com/yibie/org-include-inline][github: yibie/org-include-inline]]
;; - UUID-based includes work; CUSTOM_ID does not; export from UUID breaks
;; - With the mode on, every =#+INCLUDE= that targets a CUSTOM_ID gets an error overlay on each refresh (198 overlays from two INCLUDE lines in rmeth.org, [2026-10-21 Wed]); the file on disk and Org's own export are unaffected; turning the mode off in that buffer clears them.
;; - Enable per buffer: ~M-x org-include-inline-mode~

;; Load only — enable per buffer with M-x org-include-inline-mode. The
;; package default (`smart') turns the mode on in every org buffer that
;; contains an #+INCLUDE line.
(use-package org-include-inline
  :vc (:url "https://github.com/yibie/org-include-inline" :vc-backend Git)
  :custom (org-include-inline-auto-enable-in-org-mode nil))
;; Use-package

(use-package org-contrib
  :ensure t)
(require 'org-checklist)
(require 'ox-extra)
(ox-extras-activate '(ignore-headlines))
;; org-ql
;; - org-ql to pull time logs as tabular data exports [[https://claude.ai/chat/c4df90a0-faa0-459e-99a5-cd8d8e3945a6]]

(use-package org-ql
  :config
  ;; org-ql parses files in hidden *temp* (fundamental-mode) buffers and renders
  ;; results in an *Org Agenda* buffer. Org 9.7+ emits a warning whenever
  ;; org-element-at-point runs outside an org-mode buffer, so every org-ql query
  ;; floods *Warnings* with benign "cannot be used in non-Org buffer" lines.
  ;; Suppress that warning type from the log entirely. (Cache warnings are a
  ;; separate type, org-element-cache, and remain visible.)
  (add-to-list 'warning-suppress-log-types '(org-element)))
;; org-roam

;; [[https://github.com/org-roam/org-roam][GitHub]]. Used only as the index of =:ID:= headings and =[[id:]]= links that org-roam-ui draws; its note-taking commands are not used, so it writes nothing to org files, only its database =~/.emacs.d/org-roam.db=. The database is updated when Emacs starts and by =M-x org-roam-db-sync=, so the graph lacks headings and links added since then.

(use-package org-roam
  :custom
  (org-roam-directory "~/repos")
  ;; org-roam-ui slows down steeply as headings are added, so the database
  ;; holds only the org and science repos: every other top-level folder of
  ;; ~/repos (as listed at startup) is excluded.
  (org-roam-file-exclude-regexp
   (mapcar (lambda (dir) (concat "\\`" (regexp-quote dir) "/"))
           (seq-difference (directory-files "~/repos" nil "\\`[^.]")
                           '("org" "science"))))
  ;; Archived headings (own or inherited ARCHIVE tag) are left out, and so
  ;; are headings with tags but no text: org-roam would skip them anyway, but
  ;; only after printing a "has no title" warning on every save of the file.
  (org-roam-db-node-include-function
   (lambda ()
     (and (not (member org-archive-tag (org-get-tags)))
          (or (not (org-at-heading-p))
              (org-string-nw-p (org-get-heading t t t t))))))
  ;; Re-reading a file into the database after each save, autosaves included,
  ;; blocks Emacs for 2 to 8 s on the large org files.
  (org-roam-db-update-on-save nil)
  :config
  (org-roam-db-autosync-mode)   ; re-reads changed files into the database when Emacs starts
  ;; org-roam-id.el advises org-id-find to answer from the database, whose
  ;; positions go stale when Syncthing changes a file this Emacs never saves;
  ;; Org's own lookup searches the live buffer and is always current.
  (advice-remove 'org-id-find #'org-roam-id-find))
;; org-roam-ui

;; [[https://github.com/org-roam/org-roam-ui][GitHub]]. Browser graph of the org-roam database: =M-x org-roam-ui-mode= serves it at http://127.0.0.1:35901 and follows the heading at point.

;; Clicking or hovering on nodes in Brave needs Shields off for 127.0.0.1:35901: Shields' fingerprinting protection shifts canvas pixel readback by 1 (81 of 100 test colors on [2026-11-18 Wed]), and the graph finds the node under the pointer by its exact pixel color on a hidden canvas.

;; Load time grows with the square of the number of headings, because the 2022 release builds its lookup tables by copying them whole for each heading added: 5,205 headings loaded in about 25 s, while 8,304 had not loaded after 5 min ([2026-11-18 Wed], fresh load in a background Brave tab).

;; Dropped nodes stay where they are put: in the installed page script =~/.emacs.d/elpa/org-roam-ui-20221105.1040/out/_next/static/chunks/pages/index-f97770bc257e872f8c86.js=, =onNodeDragEnd= is patched to =function(e){e.fx=e.x,e.fy=e.y,V(null),Ce(!1)}=, and the original is beside it as =.orig=. A package update replaces the file and drops the patch.

(use-package org-roam-ui
  :after org-roam
  ;; Resending the whole graph on every org save leaves the page's pointer
  ;; detection out of step with the drawn nodes (most nodes stop responding to
  ;; hover and click until the page reloads), so the graph picks up edits only
  ;; when the page is reloaded.
  :custom (org-roam-ui-update-on-save nil))
;; org-ros
;; https://github.com/LionyxML/ros
;; https://chatgpt.com/c/6841f0e8-c080-8005-a3ed-fc6d67a76e19

(with-eval-after-load 'org-ros
  (defun org-ros ()
    "Screenshots an image to an org-file, prompting for filename with path completion."
    (interactive)
    (if buffer-file-name
        (progn
          (message "Waiting for region selection with mouse...")
          (let* ((default-filename (concat
                                     (file-name-nondirectory buffer-file-name)
                                     "_"
                                     (format-time-string "%Y%m%d_%H%M%S")
                                     ".png"))
                 (filepath (read-file-name
                            "Save screenshot as: "
                            (file-name-directory buffer-file-name)
                            nil nil
                            default-filename)))
            ;; ensure .png extension
            (unless (string-suffix-p ".png" filepath)
              (setq filepath (concat filepath ".png")))
            ;; ensure parent directory exists
            (make-directory (file-name-directory filepath) t)
            ;; capture screenshot
            (cond ((executable-find org-ros-primary-screencapture)
                   (call-process org-ros-primary-screencapture nil nil nil org-ros-primary-screencapture-switch filepath))
                  ((executable-find org-ros-secondary-screencapture)
                   (call-process org-ros-secondary-screencapture nil nil nil org-ros-secondary-screencapture-switch filepath))
                  ((executable-find org-ros-windows-screencapture)
                   (start-process "powershell" "*PowerShell*" "powershell.exe"
                                  "-File" (expand-file-name "./printsc.ps1" org-ros-dir) filepath)))
            ;; insert Org link
            (insert (format "[[file:%s][%s]]" filepath (file-name-nondirectory filepath)))
            (org-display-inline-images t t))
          (message "File created and linked..."))
      (message "You're in a not saved buffer! Save it first!"))))
;; org-table-widget
;; [[https://github.com/yibie/org-table-widget][github: yibie/org-table-widget]]
;; - Draws Org tables as aligned widgets over the unchanged source text: long cells wrap to the window, tall tables scroll row by row, and a scrolled-off header row stays in the window's header line. Export, =#+TBLFM= formulas and Babel see the plain table.
;; - Editing: =e= on a drawn row shows the Org source with point on that row; leaving the table draws it again. ~M-x org-table-widget-toggle~ switches the table at point, ~M-x org-table-widget-mode~ the whole buffer. The keyboard cannot reach links in a drawn row (the row is one cursor stop); click them, or press =e= first.
;; - Needs TextUI from the same author and a graphical frame (terminal frames keep plain tables); neither is on MELPA. If org-modern is enabled, set =org-modern-table= to nil so the two do not style the same table.
;; - Turned on by ~js/org-table-widget-mode-maybe~ from a 0.5 s idle timer after ~org-mode-hook~, only in file-visiting buffers up to ~js/org-table-widget-max-buffer-size~ (200 KB); larger files keep plain tables.
;; - [2026-10-05 Mon] CPU profile of one career.org revert (1.2 MB, 498 table lines) in the daemon: 670 s, 99.1% inside ~org-table-widget-mode~, almost all in ~window-text-pixel-size~ called by ~org-table-widget--widths~ to measure cell widths. A C-g during that time stopped ~org-mode-hook~ before font-lock, leaving the buffer unfontified. After the size limit and idle timer: the same revert took 3.1 s (one run), with font-lock on. Tests ~jg/org-table-widget-quit-keeps-font-lock~ and ~jg/org-table-widget-skips-large-buffers~ in =tests/org-glossary-hook-test.el=.

(use-package textui
  :vc (:url "https://github.com/yibie/textui" :vc-backend Git :rev :newest))

(use-package org-table-widget
  :after (org textui)
  :vc (:url "https://github.com/yibie/org-table-widget" :vc-backend Git :rev :newest)
  :hook (org-mode . js/org-table-widget-mode-maybe))

(defvar js/org-table-widget-max-buffer-size (* 200 1024)
  "Org buffers larger than this many characters keep plain tables.")

(defun js/org-table-widget-mode-maybe ()
  "Schedule `org-table-widget-mode' for a file-visiting org buffer no larger than `js/org-table-widget-max-buffer-size'.
The widget measures the pixel width of every table cell, which takes minutes in
a large file (about 11 minutes for career.org, 1.2 MB with 498 table lines).
It is enabled from an idle timer after `org-mode-hook' returns, so neither that
time nor a C-g during it can stop the rest of the hook, including
`global-font-lock-mode-enable-in-buffer'."
  (when (and buffer-file-name
             (<= (buffer-size) js/org-table-widget-max-buffer-size))
    ;; Buffer as a timer argument, not a closure variable (see
    ;; js/org-glossary-mode-maybe).
    (run-with-idle-timer 0.5 nil #'js/org-table-widget-mode-enable (current-buffer))))
(defun js/org-table-widget-mode-enable (buf)
  "Enable `org-table-widget-mode' in BUF when it is still a live org buffer."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (when (and (derived-mode-p 'org-mode)
                 (not (bound-and-true-p org-table-widget-mode)))
        (with-demoted-errors "org-table-widget-mode failed: %S"
          (org-table-widget-mode 1))))))
;; ox-gfm

(use-package ox-gfm
  :after org)
;; ox-pandoc

(use-package ox-pandoc
  :after org
  :config
  (setq org-pandoc-options-for-docx '((standalone . nil)))
  )
;; persistent-scratch

(setq initial-major-mode 'org-mode)

(use-package persistent-scratch
  :config
  (persistent-scratch-setup-default))
;; Python

;; Use-package

;; Persist minibuffer history across sessions so vertico and consult sort
;; recently used candidates first
(use-package savehist
  :init
  (savehist-mode))
;; snakemake-mode

(use-package snakemake-mode)
(defcustom snakemake-indent-field-offset nil
  "Offset for field indentation."
  :type 'integer)

(defcustom snakemake-indent-value-offset nil
  "Offset for field values that the line below the field key."
  :type 'integer)

;; snakemake org-babel blocks are tangle-only (they build Snakefiles); there is
;; no ob-snakemake providing an execute function. Without this stub, exporting
;; any file containing a snakemake block warns "No org-babel-execute function
;; for snakemake." A no-op execute fn declares the language non-evaluable and
;; silences the export warning. (:eval no header-arg does NOT suppress it.)
(defun org-babel-execute:snakemake (body params)
  "No-op: snakemake blocks are tangle-only and never executed by babel."
  nil)
;; Tree-sitter
;; Built-in =treesit= (Emacs 29+) replaces the MELPA =tree-sitter= / =tree-sitter-langs= packages. Grammars compile into =~/.emacs.d/tree-sitter/= on first startup if missing (needs =git= and a C compiler on PATH); versions are pinned to tags known to work with the Emacs 30 ABI. Only =.py= and shell files are remapped to the tree-sitter modes. Org source-edit buffers are not affected: =org-src-get-lang-mode= ignores =major-mode-remap-alist= in Org 9.7, so a =python= block still opens in =python-mode=. Hooks that must run in both the classic and tree-sitter modes are attached to the shared parents =python-base-mode-hook= and =sh-base-mode-hook= (Eglot, Elpy, essh, flycheck). YAML stays on =yaml-mode= because =yaml-ts-mode= derives from =text-mode= and Org src blocks force =yaml-mode= anyway.

(use-package treesit
  :ensure nil
  :if (treesit-available-p)
  :config
  (setq treesit-language-source-alist
        '((python "https://github.com/tree-sitter/tree-sitter-python" "v0.23.6")
          (bash "https://github.com/tree-sitter/tree-sitter-bash" "v0.23.3")))
  ;; Compile any missing grammar at startup
  (dolist (lang (mapcar #'car treesit-language-source-alist))
    (unless (treesit-language-available-p lang)
      (condition-case err
          (treesit-install-language-grammar lang)
        (error (message "treesit: grammar install for %s failed: %s" lang err)))))
  ;; Open files in the tree-sitter modes; bash-ts-mode falls back to sh-mode
  ;; for non-bash scripts
  (when (treesit-language-available-p 'python)
    (add-to-list 'major-mode-remap-alist '(python-mode . python-ts-mode)))
  (when (treesit-language-available-p 'bash)
    (add-to-list 'major-mode-remap-alist '(sh-mode . bash-ts-mode))))
;; Use `consult-completion-in-region' if Vertico is enabled.

;; Otherwise use the default `completion--in-region' function.
(setq completion-in-region-function
      (lambda (&rest args)
        (apply (if vertico-mode
                   #'consult-completion-in-region
                 #'completion--in-region)
               args)))
;; other

;; Ensure you have these packages installed
(use-package vertico
  :ensure t
  :config
  (vertico-mode)
  ;; Performance improvements
  (setq vertico-count 10)
  (setq vertico-cycle nil)
  (setq vertico-preselect 'first))

;; orderless, marginalia, savehist, and read-extended-command-predicate are
;; configured in their own Package configuration entries

(use-package consult
  :ensure t
  :bind (("C-x b" . consult-buffer)
         ("M-y" . consult-yank-pop)
         ("C-s" . consult-line)
         ("M-g g" . consult-goto-line)
         ("M-g M-g" . consult-goto-line)
         ("C-M-l" . consult-imenu)
         :map minibuffer-local-map
         ("M-r" . consult-history))
  :init
  (setq register-preview-delay 0
        register-preview-function #'consult-register-preview)
  ;; Optionally configure preview
  (autoload 'consult-register-window "consult")
  (setq consult-register-window-function #'consult-register-window)
  ;; Optionally configure narrowing key
  (setq consult-narrow-key "<"))

;; Enable vertico-directory for better directory navigation
;; (ships inside the vertico package; no separate install)
(use-package vertico-directory
  :ensure nil
  :after vertico
  :bind (:map vertico-map
              ("RET" . vertico-directory-enter)
              ("DEL" . vertico-directory-delete-char)
              ("M-DEL" . vertico-directory-delete-word)))

;; Example configuration for more intuitive completion cycling
(define-key vertico-map (kbd "TAB") #'minibuffer-complete)
(define-key vertico-map (kbd "C-n") #'vertico-next)
(define-key vertico-map (kbd "C-p") #'vertico-previous)
;; vterm
;; - exit nano w/ Esc Esc X [[https://stackoverflow.com/questions/66771206/how-do-i-exit-nano-in-emacs-26-3][SO: exit nano in emacs]]
;; - [[https://www.reddit.com/r/emacs/comments/op4fcm/send_command_to_vterm_and_execute_it/][Reddit: send command to vterm]]

;; CUA registers in emulation-mode-map-alists (higher priority than
;; minor-mode-overriding-map-alist), so we override at the same level.
(defvar my/vterm-keys-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-v") #'vterm-yank)
    (define-key map (kbd "C-z") #'vterm-undo)
    map))

(define-minor-mode my/vterm-override-mode
  "Override CUA keys in vterm."
  :keymap my/vterm-keys-map)

;; push (not add-to-list) so our entry lands BEFORE cua--keymap-alist,
;; which CUA adds early — otherwise CUA's C-v binding wins.
(push `((my/vterm-override-mode . ,my/vterm-keys-map))
      emulation-mode-map-alists)

(defun my/vterm-insert-file-path ()
  "Insert a file path into vterm using Emacs completion."
  (interactive)
  (let ((path (read-file-name "Path: ")))
    (vterm-insert path)))

(use-package vterm
  :init
  (add-hook 'vterm-mode-hook #'my/vterm-override-mode)
  :config
  (setq vterm-max-scrollback 100000)
  ;; S-TAB: Emacs path completion in vterm (useful for claude-code-ide prompts)
  (define-key vterm-mode-map [backtab] #'my/vterm-insert-file-path)
  (custom-set-faces
   '(vterm-color-blue ((t (:foreground "#477EFC" :background "#477EFC"))))))

;; Apply an ansible playbook to a machine, in a vterm. TARGET-addressed: runs locally (=-c local=) when you are on TARGET, otherwise pushes over SSH (inventory =TARGET,=). Used by =elisp:= links in the maintenance.org weekly checklist so either machine can be maintained from either machine. The =--ask-vault-pass= prompt and output stay interactive in the vterm. Clears =ANSIBLE_SSH_ARGS= on the push path so an =ssh_args= setting in [[file:~/.ansible.cfg][~/.ansible.cfg]] (such as a ProxyCommand for a cloud VM) cannot route the connection elsewhere; TARGET is reached directly via [[file:~/.ssh/config.d/][~/.ssh/config.d]].

(defun js/ansible-run (playbook target &optional vault become)
  "Apply ansible PLAYBOOK to machine TARGET, in a vterm.
If TARGET matches the local machine (`system-name'), run locally with
-c local.  Otherwise push to TARGET over SSH (inventory \"TARGET,\"),
clearing ANSIBLE_SSH_ARGS so an ssh_args setting in ~/.ansible.cfg
cannot route the connection elsewhere.  With VAULT add
--ask-vault-pass; with BECOME add --ask-become-pass."
  (let* ((pb (expand-file-name playbook))
         (default-directory (file-name-directory pb))
         (local (string-prefix-p target (system-name)))
         (conn (if local
                   "ansible-playbook -i localhost, -c local"
                 (format "ANSIBLE_SSH_ARGS='' ansible-playbook -i '%s,'" target)))
         (cmd (format "%s %s%s%s" conn
                      (if vault "--ask-vault-pass " "")
                      (if become "--ask-become-pass " "")
                      pb)))
    (with-current-buffer (vterm (format "*ansible:%s:%s*" target (file-name-base pb)))
      (vterm-send-string cmd)
      (vterm-send-return))))

;; Run one shell command on a machine, in a vterm. Same host addressing as =js/ansible-run=: runs directly when HOST is this machine, otherwise over =ssh -t HOST=. The remote command runs inside =bash -lc= because a bare ssh command gets a non-login PATH without =~/.local/bin=, where pip-installed tools such as trash-cli live. Used by =elisp:= links in the maintenance.org weekly checklist (trash review) so the command runs on the named machine from either machine and its output stays visible in the vterm.

(defun js/vterm-run (host cmd)
  "Run shell CMD on HOST in a vterm.
If HOST matches the local machine (`system-name'), run CMD directly;
otherwise run it over `ssh -t HOST' inside a login shell so PATH
includes ~/.local/bin."
  (let ((full (if (string-prefix-p host (system-name))
                  cmd
                (format "ssh -t %s %s" host
                        (shell-quote-argument
                         (format "bash -lc %s" (shell-quote-argument cmd)))))))
    (with-current-buffer (vterm (format "*%s:%s*" host (car (split-string cmd))))
      (vterm-send-string full)
      (vterm-send-return))))

;; Open a new vterm buffer in its own frame.

(defun open-vterm-in-new-frame ()
  "Open a new vterm buffer in a new frame."
  (interactive)
  (let* ((current-prefix-arg '(4))  ; simulate pressing C-u
         (timestamp (format-time-string "%Y%m%d%H%M%S")) ; timestamp generated
         (buffer-name (concat "TEST-" timestamp)) ; buffer-name created
         (new-frame (make-frame))) ; create new frame
    (select-frame-set-input-focus new-frame) ; focus the new frame
    (call-interactively 'vterm)    ; execute M-x vterm
    ;; Rename the buffer.
    (rename-buffer buffer-name t)))  ; The t parameter forces the renaming even if a buffer named "TEST-<timestamp>" already exists.

;; Reset a garbled vterm display (=C-c C-r=): clear scrollback and send =reset=.

;; Reset garbled vterm display (narrow columns, corrupted output, drifted TUI)
(defun js/vterm-reset-display ()
  (interactive)
  (vterm-clear-scrollback)
  (vterm-send-string "reset\n"))

(with-eval-after-load 'vterm
  (define-key vterm-mode-map (kbd "C-c C-r") #'js/vterm-reset-display))
;; Use-package

(use-package web-mode
  :mode ("\\.phtml\\'"
         "\\.tpl\\.php\\'"
         "\\.[agj]sp\\'"
         "\\.as[cp]x\\'"
         "\\.erb\\'"
         "\\.mustache\\'"
         "\\.djhtml\\'"
         "\\.html?\\'"))
;; Use-package

(use-package whisper
  :load-path "~/.emacs.d/lisp/whisper"
  :config
  (setq whisper-install-directory "~/.emacs.d/.cache/whisper.cpp/"
        whisper-model "base"
        whisper-language "en"
        whisper-translate nil
        whisper-use-threads (/ (num-processors) 2)
        ;; Newer whisper.cpp sends transcription to stderr with --print-progress
        whisper-show-progress-in-mode-line nil)
  ;; Machine-specific mic: Logitech Webcam C925e on jeff-beast
  (when (string= (system-name) "jeff-beast")
    (setq whisper--ffmpeg-input-device
          "alsa_input.usb-046d_Logitech_Webcam_C925e_9891F59F-02.analog-stereo"))
  ;; Remove read-only guard so whisper works in vterm
  (setq whisper-before-transcription-hook nil)
  ;; Track vterm origin for direct text insertion
  (defvar my/whisper--vterm-target nil)
  ;; When non-nil, skip vterm-send-return after transcription (WW chord)
  (defvar my/whisper--no-return nil)
  ;; In vterm: send transcription via vterm-send-string, clear stdout buffer
  ;; so whisper skips creating a display buffer
  (add-hook 'whisper-after-transcription-hook
            (lambda ()
              (when my/whisper--vterm-target
                (let ((text (buffer-substring-no-properties (point-min) (point-max))))
                  (with-current-buffer my/whisper--vterm-target
                    (vterm-send-string text)
                    (unless my/whisper--no-return
                      ;; Claude Code needs a delay between text and return
                      ;; (matches claude-code-ide-send-prompt pattern)
                      (sit-for 0.1)
                      (vterm-send-return))))
                (erase-buffer)
                ;; Reset state here — whisper-after-insert-hook won't fire
                ;; when transcription goes to vterm (buffer is erased)
                (setq my/whisper--vterm-target nil
                      my/whisper--no-return nil
                      whisper-insert-text-at-point t))))
  ;; Drop sound tags and fix known mishearings with the same filter as the
  ;; system-wide dictation key (~/repos/org/bin/dictation-fix). Depth -90 runs
  ;; it before the vterm hook above, which sends the text and erases it.
  (defun js/whisper-fix-transcription ()
    "Replace the transcription buffer with its dictation-fix output."
    (let ((fix (expand-file-name "~/repos/org/bin/dictation-fix")))
      (when (file-executable-p fix)
        (call-process-region (point-min) (point-max) fix t '(t nil) nil))))
  (add-hook 'whisper-after-transcription-hook #'js/whisper-fix-transcription -90)
  ;; Restore state after each run
  (add-hook 'whisper-after-insert-hook
            (lambda ()
              (setq whisper-insert-text-at-point t
                    my/whisper--vterm-target nil
                    my/whisper--no-return nil)))
  ;; ffmpeg 4.4 drops audio on signals; send "q" to stdin for clean shutdown.
  ;; In vterm, disable insert-at-point so vterm hook handles it instead.
  (advice-add 'whisper-run :around
              (lambda (orig-fn &optional arg)
                (if (process-live-p whisper--recording-process)
                    (process-send-string whisper--recording-process "q")
                  (when (derived-mode-p 'vterm-mode)
                    (setq my/whisper--vterm-target (current-buffer)
                          whisper-insert-text-at-point nil))
                  (funcall orig-fn arg)))
              '((name . my/whisper-quit-for-ffmpeg)))
  (defun my/whisper-run-with-mic ()
    "Boost mic to 100% before invoking whisper-run."
    (interactive)
    (let ((source (if (string= (system-name) "jeff-beast")
                      "alsa_input.usb-046d_Logitech_Webcam_C925e_9891F59F-02.analog-stereo"
                    (string-trim (shell-command-to-string "pactl get-default-source")))))
      (call-process "pactl" nil nil nil "set-source-volume" source "65536"))
    (whisper-run))
  (defun my/whisper-run-with-mic-no-return ()
    "Stop whisper recording without sending return in vterm."
    (interactive)
    (setq my/whisper--no-return t)
    (if (process-live-p whisper--recording-process)
        (process-send-string whisper--recording-process "q")
      (my/whisper-run-with-mic)))
  (key-chord-define-global "ww" 'my/whisper-run-with-mic)
  (key-chord-define-global "WW" 'my/whisper-run-with-mic-no-return))
;; yaml

(use-package yaml-mode)
;; Use-package

(use-package yasnippet
  :init
  ;; Ensure the snippets directory exists
  (let ((snippets-dir "~/.emacs.d/snippets"))
    (unless (file-directory-p snippets-dir)
      (make-directory snippets-dir t)))

  ;; Dynamically add subdirectories in ~/.emacs.d/snippets to yas-snippet-dirs
  (setq yas-snippet-dirs
        (directory-files "~/.emacs.d/snippets" t "^[^.]+")) ; Directories only
  :config
  (yas-global-mode 1) ; Enable yasnippet globally
  (define-key yas-minor-mode-map (kbd "<C-tab>") 'yas-expand))
;; (use-package yasnippet
;;   :init
;;   ;; Dynamically add subdirectories in ~/.emacs.d/snippets to yas-snippet-dirs
;;   (setq yas-snippet-dirs
;;         (directory-files "~/.emacs.d/snippets" t "^[^.]+")) ; Directories only, no append needed
;;    :config
;;   (yas-global-mode 1) ; Enable yasnippet globally
;;   (define-key yas-minor-mode-map (kbd "<C-tab>") 'yas-expand))
(defun my-org-mode-hook ()
  (setq-local yas-buffer-local-condition
              '(not (org-in-src-block-p t))))
(add-hook 'org-mode-hook #'my-org-mode-hook)
;; Prevent company mode during expansions

(add-hook 'yas-before-expand-snippet-hook (lambda () (setq-local company-backends nil)))
(add-hook 'yas-after-exit-snippet-hook    (lambda () (kill-local-variable 'company-backends)))
;; Provide a setting to auto-expand snippets

(setq require-final-newline nil)
(defun yas-auto-expand ()
  "Function to allow automatic expansion of snippets which contain a condition, auto."

  (when yas-minor-mode
    (let ((yas-buffer-local-condition ''(require-snippet-condition . auto)))
      (yas-expand))))

(defun my-yas-try-expanding-auto-snippets ()
  (when yas-minor-mode
    (let ((yas-buffer-local-condition ''(require-snippet-condition . auto)))
      (yas-expand))))

(add-hook 'post-command-hook #'my-yas-try-expanding-auto-snippets)
;; org-repeat-by-cron

(use-package org-repeat-by-cron
  :ensure t
  :config
  (global-org-repeat-by-cron-mode))

;; - https://github.com/TomoeMami/org-repeat-by-cron.el
;; - A =:REPEAT_CRON:= value stored in double quotes loses its minute: the package reads the leading ="30= of ="30 13 * * 3#1,3#2,3#3,3#5"= as minute 0, so marking the [[id:8fe3f336-c9fa-484e-bf79-fb24b379a949][CANPREDICT planning task]] DONE moved it to 13:00 instead of 13:30 (batch test 2026-10-01: quoted 13:00, unquoted 13:30). Rules whose minute is 0, or that have no time fields, give the same time either way.
;; - The package moves only SCHEDULED and DEADLINE. The block below extends it to an appointment: a TODO entry with a =:REPEAT_TS_CRON:= rule and a plain active timestamp in its body (e.g. =<2026-09-23 Wed 14:00-15:00>= with ="0 14 * * 3#4"=) moves that timestamp to the next cron match when marked DONE, and returns to TODO. Only the first body timestamp follows the rule; a SCHEDULED without a repeater on the same entry is deleted by org's repeat step, and a DEADLINE without one does not move. Diary sexps are not used for this because they cannot be cycled with a TODO state.
;; - [2026-11-04 Wed] =js/repeat-ts-cron--next= now drops double quotes around a =:REPEAT_TS_CRON:= rule, which had moved the bioinformatics huddle from 08:30 to 08:00 on DONE (the =mod.meeting.series= snippet writes the quotes). Test: =tests/repeat-ts-cron-test.el=.
;; - On DONE, =org-auto-repeat-maybe= shifts every repeating timestamp in the entry, not only the first: it loops =re-search-forward org-repeat-re= up to =org-entry-end-position= (org.el, Emacs 29.1, near line 10824). An entry holding two =++1w= body timestamps (a Tuesday and a Friday meeting) moves both a week on each DONE. A two-day series is one =:REPEAT_TS_CRON:= rule such as ="0 9 * * 2,5"= on one plain body timestamp.

;; Mechanism: before org's repeat step, a temporary "+1d" repeater is
;; added to the body timestamp so `org-auto-repeat-maybe' resets the
;; state and logs the repeat; `org-trigger-hook' then overwrites the
;; timestamp with the cron result.  The property name differs from
;; REPEAT_CRON so the package leaves these entries alone (it would add
;; a SCHEDULED line).

(defvar js/repeat-ts-cron-prop "REPEAT_TS_CRON"
  "Property holding the cron rule (3 or 5 fields) for the body timestamp.")

(defvar org-state)                      ; bound by `org-todo' around its hooks

(defvar js/repeat-ts-cron--orig nil
  "Body timestamp as it was before this DONE transition shifted it.")

(defconst js/repeat-ts-cron--ts-re
  "<\\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}[^>\n]*\\)>"
  "Plain active timestamp; diary sexps (<%%...>) do not match.")

(defun js/repeat-ts-cron--find ()
  "Put point after the first plain active timestamp in the entry body.
The heading line, planning line, and drawers are skipped.  Match data
is set on success; return nil when the body has no timestamp."
  (org-back-to-heading t)
  (let ((end (org-entry-end-position)))
    (org-end-of-meta-data t)
    (re-search-forward js/repeat-ts-cron--ts-re end t)))

(defun js/repeat-ts-cron--prepare ()
  "On a change to a DONE state, save the body timestamp and add a repeater.
Runs from `org-after-todo-state-change-hook', before org's repeat step."
  (when (and (member org-state org-done-keywords)
             (org-entry-get nil js/repeat-ts-cron-prop))
    (save-excursion
      (when (js/repeat-ts-cron--find)
        (let ((ts (match-string 0)))
          (setq js/repeat-ts-cron--orig ts)
          (unless (string-match-p org-repeat-re ts)
            (replace-match (concat (substring ts 0 -1) " +1d>") t t)))))))

(defun js/repeat-ts-cron--next (rule orig &optional from-orig)
  "Return the timestamp string for the first match of RULE after ORIG.
The search starts at the later of ORIG and now, so a meeting marked
DONE before it starts still moves to the following occurrence; with
FROM-ORIG it starts at ORIG, so feeding each result back in lists the
series in order.  Time of day and range length are kept from ORIG.
Double quotes around RULE are dropped: the cron parser reads a leading
\"30 as minute 0."
  (let* ((rule (string-trim rule "[\" \t]+" "[\" \t]+"))
         (arity (org-repeat-by-cron--cron-rule-arity rule))
         (has-time (string-match "\\([0-9]\\{1,2\\}\\):\\([0-9]\\{2\\}\\)" orig))
         ;; A 3-field rule takes its minute and hour from ORIG, so the
         ;; search sees the real start time rather than midnight.
         (cron (if (and (eq arity 3) has-time)
                   (format "%d %d %s"
                           (string-to-number (match-string 2 orig))
                           (string-to-number (match-string 1 orig))
                           (string-trim rule))
                 (org-repeat-by-cron--normalize-cron-rule rule)))
         (orig-time (org-time-string-to-time orig))
         (base (if (and (not from-orig) (time-less-p orig-time nil))
                   (current-time)
                 orig-time))
         (next (and cron (org-repeat-by-cron-next-time cron base))))
    (when next
      (concat "<"
              (format-time-string
               (if (or has-time (eq arity 5)) "%Y-%m-%d %a %H:%M" "%Y-%m-%d %a")
               next)
              (or (org-repeat-by-cron--extract-time-range-end orig next) "")
              ">"))))

(defun js/repeat-ts-cron--on-done (change-plist)
  "Replace the body timestamp with the next cron match.
Runs from `org-trigger-hook' after org's repeat step.  CHANGE-PLIST
carries the :from and :to states."
  (let ((from (format "%s" (plist-get change-plist :from)))
        (to (format "%s" (plist-get change-plist :to)))
        (rule (org-entry-get nil js/repeat-ts-cron-prop))
        (orig js/repeat-ts-cron--orig))
    ;; The reset to TODO inside `org-auto-repeat-maybe' re-enters this
    ;; hook (DONE -> TODO); only the outer TODO -> DONE call consumes ORIG.
    (when (and rule orig
               (not (member from org-done-keywords))
               (member to org-done-keywords))
      (setq js/repeat-ts-cron--orig nil)
      (let ((new (js/repeat-ts-cron--next rule orig)))
        (if (not new)
            (message "[repeat-ts-cron] No match for rule %s" rule)
          (save-excursion
            (when (js/repeat-ts-cron--find)
              (replace-match new t t)
              (message "[repeat-ts-cron] Timestamp moved to %s" new))))))))

(add-hook 'org-after-todo-state-change-hook #'js/repeat-ts-cron--prepare)
(add-hook 'org-trigger-hook #'js/repeat-ts-cron--on-done)

(defun js/repeat-ts-cron-cycle ()
  "Mark the repeating entry at point DONE, then check that it moved to its next date.
For a :REPEAT_TS_CRON: entry the body timestamp must equal the rule's next match, and
for a :REPEAT_CRON: entry SCHEDULED must change.  The entry must be open again and its
LOGBOOK must hold a DONE line stamped today.  Any other result signals an error, so
`js/org-at-id-nosteal' undoes the edit.  Return a line naming the old and new date."
  (org-back-to-heading t)
  (let* ((ts-rule (org-entry-get nil js/repeat-ts-cron-prop))
         (cron-rule (org-entry-get nil "REPEAT_CRON"))
         (old-ts (save-excursion (and (js/repeat-ts-cron--find) (match-string-no-properties 0))))
         (expected (and ts-rule old-ts (js/repeat-ts-cron--next ts-rule old-ts)))
         (old-sched (org-entry-get nil "SCHEDULED"))
         (today (format-time-string "%Y-%m-%d")))
    (unless (or ts-rule cron-rule)
      (error "js/repeat-ts-cron-cycle: entry has no REPEAT_TS_CRON or REPEAT_CRON"))
    (when (and ts-rule (not expected))
      (error "js/repeat-ts-cron-cycle: no body timestamp or no match for rule %s" ts-rule))
    (org-todo "DONE")
    ;; With `org-inhibit-logging' bound to note, org queues the state line on
    ;; `post-command-hook', which never runs inside an --eval; write it now.
    (when (or (memq 'org-add-log-note post-command-hook)
              (memq 'org-add-log-note (default-value 'post-command-hook)))
      (org-add-log-note))
    (org-back-to-heading t)
    (let ((state (org-get-todo-state))
          (new-ts (save-excursion (and (js/repeat-ts-cron--find) (match-string-no-properties 0))))
          (new-sched (org-entry-get nil "SCHEDULED"))
          (logged (save-excursion
                    (re-search-forward (concat "^[ \t]*- State \"DONE\" .*\\[" today)
                                       (org-entry-end-position) t))))
      (cond
       ((member state org-done-keywords)
        (error "js/repeat-ts-cron-cycle: entry stayed %s" state))
       ((and ts-rule (not (equal new-ts expected)))
        (error "js/repeat-ts-cron-cycle: timestamp is %s, rule gives %s" new-ts expected))
       ((and cron-rule (not ts-rule) (equal new-sched old-sched))
        (error "js/repeat-ts-cron-cycle: SCHEDULED stayed %s" old-sched))
       ((not logged)
        (error "js/repeat-ts-cron-cycle: no DONE line for today in the LOGBOOK")))
      (format "%s: %s -> %s" (org-get-heading t t t t)
              (if ts-rule old-ts old-sched) (if ts-rule new-ts new-sched)))))

;; - A heading with =:REPEAT_CRON:= and =:REPEAT_SKIP: NAME= never lands on a day listed in =~/.cache/repeat-skip/NAME= (one date per line). Marking it DONE moves it to the next rule match not on the list. =NAME= is =school= for the school drop-off and pickups; =day-capacity no-school= writes that list from the school calendar every 6 hours, and after each write jeff-beast moves any marked open heading that stands on a listed day. With no list file, the rule applies alone. Test: =tests/repeat-skip-test.el=.

(defvar js/repeat-skip-prop "REPEAT_SKIP"
  "Property naming the list of days a :REPEAT_CRON: entry must not land on.")

(defvar js/repeat-skip-dir (expand-file-name "~/.cache/repeat-skip/")
  "Directory of day lists, one ISO date per line, named by the property value.")

(defvar js/repeat-skip-sources
  '(("school" "~/.claude/bin/day-capacity" "no-school"))
  "List of (NAME PROGRAM ARG...): the command that prints each day list.")

(defun js/repeat-skip--days (name)
  "Return the ISO dates in the list NAME, or nil when there is no list."
  (let ((file (expand-file-name name js/repeat-skip-dir)))
    (when (file-readable-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (split-string (buffer-string) "\n" t "[ \t]+")))))

(defun js/repeat-skip--next-time (orig cron start &rest args)
  "Around advice: pass over the days the entry at point must skip.
ORIG is `org-repeat-by-cron-next-time', called with CRON, START and ARGS."
  (let* ((next (apply orig cron start args))
         (name (and next (derived-mode-p 'org-mode)
                    (not (org-before-first-heading-p))
                    (org-entry-get nil js/repeat-skip-prop)))
         (days (and name (js/repeat-skip--days name))))
    (while (and next days (member (format-time-string "%F" next) days))
      (setq next (apply orig cron next args)))
    next))

(defun js/repeat-skip--move ()
  "Move the entry at point off a skipped day; return non-nil when it moved."
  (let* ((sched (org-entry-get nil "SCHEDULED"))
         (rule (org-entry-get nil org-repeat-by-cron-cron-prop))
         (days (js/repeat-skip--days (org-entry-get nil js/repeat-skip-prop)))
         (cron (and rule (org-repeat-by-cron--normalize-cron-rule
                          (string-trim rule "[\" \t]+" "[\" \t]+")))))
    (when (and sched cron (not (org-entry-is-done-p))
               (member (substring sched 1 11) days))
      (let ((next (org-repeat-by-cron-next-time
                   cron (org-time-string-to-time sched)
                   (equal (org-entry-get nil org-repeat-by-cron-day-and-prop) "t"))))
        (when next
          ;; Only the date changes; the time of day and range end stay.
          (let ((new (concat (format-time-string "%Y-%m-%d %a" next)
                             (substring sched 15 -1))))
            (save-excursion
              (org-back-to-heading t)
              (when (search-forward sched (org-entry-end-position) t)
                (replace-match (concat "<" new ">") t t)))
            (org-entry-put nil org-repeat-by-cron-anchor-prop new)
            t))))))

(defun js/repeat-skip-fix (&optional files)
  "Move every marked open entry in FILES off its skipped days; return the count.
FILES defaults to the agenda files.  A buffer with unsaved edits, or
one that differs from its file on disk, is left alone."
  (let ((count 0))
    (dolist (file (or files (org-agenda-files)))
      (when (file-readable-p file)
        (with-current-buffer (find-file-noselect file)
          (unless (or (buffer-modified-p)
                      (not (verify-visited-file-modtime (current-buffer))))
            (org-with-wide-buffer
             (goto-char (point-min))
             (while (re-search-forward
                     (format "^[ \t]*:%s:" js/repeat-skip-prop) nil t)
               (when (js/repeat-skip--move)
                 (setq count (1+ count)))
               (outline-next-heading)))
            (when (buffer-modified-p) (save-buffer))))))
    count))

(defun js/repeat-skip-refresh ()
  "Rewrite each day list in the background, then move entries on jeff-beast.
A failed or empty read keeps the existing list."
  (make-directory js/repeat-skip-dir t)
  (dolist (source js/repeat-skip-sources)
    (let ((file (expand-file-name (car source) js/repeat-skip-dir))
          (buffer (generate-new-buffer (format " *repeat-skip %s*" (car source)))))
      (make-process
       :name "repeat-skip" :buffer buffer :noquery t
       :stderr (get-buffer-create " *repeat-skip errors*")
       :command (cons (expand-file-name (cadr source)) (cddr source))
       :sentinel
       (lambda (process _event)
         (when (memq (process-status process) '(exit signal))
           (when (and (eq (process-exit-status process) 0)
                      (> (buffer-size buffer) 1))
             (with-current-buffer buffer
               (write-region nil nil file nil 'silent))
             (when (equal (system-name) "jeff-beast")
               (js/repeat-skip-fix)))
           (kill-buffer buffer)))))))

(advice-add 'org-repeat-by-cron-next-time :around #'js/repeat-skip--next-time)
(defvar js/repeat-skip-timer nil "Timer that refreshes the day lists.")
(when (timerp js/repeat-skip-timer) (cancel-timer js/repeat-skip-timer))
(when (daemonp)
  (setq js/repeat-skip-timer (run-with-timer 120 (* 6 3600) #'js/repeat-skip-refresh)))
