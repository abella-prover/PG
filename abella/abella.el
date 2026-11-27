;;; abella.el --- Proof General instance for Abella -*- lexical-binding: t -*-

;; This file is part of Proof General.

;; Copyright (C) 2011-2024 INRIA

;; Authors: Clement Houtmann <Clement.Houtmann@inria.fr>
;;          Kaustuv Chaudhuri <kaustuv@chaudhuri.info>

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Proof General support for the Abella theorem prover.  See
;; https://abella-prover.org/ for more information.

;;; Code:

(require 'proof)
(require 'proof-easy-config)
(require 'abella-syntax)

(defcustom abella-prog-name "abella"
  "Name or path of the Abella executable."
  :type 'file
  :group 'abella)

(defun abella-find-and-forget (span)
  "Return the commands needed to forget back to SPAN.
Abella has no command for forgetting a declaration, so undo the
processed commands one at a time."
  (let (commands)
    (while span
      (unless (memq (span-property span 'type) '(comment proverproc))
        (push "#back." commands))
      (setq span (next-span span 'type)))
    commands))

(defun abella-shell-handle-output (_cmd output)
  "Clear the goals buffer when OUTPUT reports a finished proof."
  (when (string-match "Proof \\(?:completed\\|ABORTED\\)\\b" output)
    (proof-clean-buffer proof-goals-buffer)))

(defconst abella--name-regexp
  "\\=[A-Za-z=`'?$][A-Za-z=`'?$0-9_/*@+#!~-]*"
  "Regular expression matching an Abella identifier at point.")

(defun abella--skip-trivia ()
  "Skip whitespace, `%' line comments, and nested `/* ... */' comments.
Return non-nil on success, or nil if an unclosed block comment is hit."
  (let ((ok t)
        (advanced t))
    (while (and ok advanced)
      (setq advanced nil)
      (when (looking-at "\\=[ \t\r\n]+")
        (goto-char (match-end 0))
        (setq advanced t))
      (cond
       ((looking-at "\\=%[^\n]*")
        (goto-char (match-end 0))
        (setq advanced t))
       ((looking-at "\\=/\\*")
        (goto-char (match-end 0))
        (let ((depth 1))
          (while (and (> depth 0)
                      (re-search-forward "/\\*\\|\\*/" nil t))
            (if (string= (match-string 0) "/*")
                (setq depth (1+ depth))
              (setq depth (1- depth))))
          (if (> depth 0)
              (setq ok nil)
            (setq advanced t))))))
    ok))

(defun abella--try-parse-subgoal-spec ()
  "Try to parse a subgoal naming hint (`hspec =>') starting at point.
If successful, leave point right after `=>' and return non-nil.
Otherwise restore point and return nil."
  (let ((start (point)))
    (if (not (abella--skip-trivia))
        (progn (goto-char start) nil)
      (cond
       ((eq (char-after) ?\[)
        (forward-char 1)
        (let ((done nil)
              (valid t))
          (while (and valid (not done))
            (if (not (abella--skip-trivia))
                (setq valid nil)
              (cond
               ((eq (char-after) ?\])
                (forward-char 1)
                (setq done t))
               ((memq (char-after) '(?| ?! ?_))
                (forward-char 1))
               ((looking-at abella--name-regexp)
                (let ((word (match-string-no-properties 0)))
                  (goto-char (match-end 0))
                  (when (or (eq (char-after) ?.)
                            (member word abella-all-keywords))
                    (setq valid nil))))
               (t (setq valid nil)))))
          (if (and valid done (abella--skip-trivia) (looking-at "\\==>"))
              (progn (goto-char (match-end 0)) t)
            (goto-char start)
            nil)))
       (t
        (let ((has-hint nil)
              (done nil)
              (valid t))
          (while (and valid (not done))
            (if (not (abella--skip-trivia))
                (setq valid nil)
              (cond
               ((looking-at "\\==>")
                (if has-hint
                    (progn (goto-char (match-end 0))
                           (setq done t))
                  (setq valid nil)))
               ((eq (char-after) ?!)
                (forward-char 1)
                (if (not (abella--skip-trivia))
                    (setq valid nil)
                  (cond
                   ((eq (char-after) ?_)
                    (forward-char 1)
                    (setq has-hint t))
                   ((and (not (looking-at "\\==>"))
                         (looking-at abella--name-regexp))
                    (let ((word (match-string-no-properties 0)))
                      (goto-char (match-end 0))
                      (if (or (eq (char-after) ?.)
                              (member word abella-all-keywords))
                          (setq valid nil)
                        (setq has-hint t))))
                   (t (setq valid nil)))))
               ((eq (char-after) ?_)
                (forward-char 1)
                (setq has-hint t))
               ((looking-at abella--name-regexp)
                (let ((word (match-string-no-properties 0)))
                  (goto-char (match-end 0))
                  (if (or (eq (char-after) ?.)
                          (member word abella-all-keywords))
                      (setq valid nil)
                    (setq has-hint t))))
               (t (setq valid nil)))))
          (if (and valid done)
              t
            (goto-char start)
            nil)))))))

(defun abella-script-parse-function ()
  "Find the end of the next Abella command.
Like `proof-script-generic-parse-cmdend', but also recognizes
subgoal bullets (`-', `+', `*', or longer runs of one of these)
and subgoal naming hints (`hspec =>' or `[...] =>'), which are
complete commands without a terminating period.  A `-' followed by
`>' starts `->' and a `*' run followed by `/' ends a comment, so
neither is a bullet; any other follower is allowed, so `-search.'
also starts with a bullet, as in Abella itself."
  (let ((start (point)))
    (if (looking-at "\\=\\(?1:-+\\|\\++\\|\\*+\\)")
        (let ((bullet (match-string 1)))
          (goto-char (match-end 1))
          (if (or (and (string= bullet "-") (eq (char-after) ?>))
                  (and (string-prefix-p "*" bullet) (eq (char-after) ?/)))
              ;; `->' or `*/': not a bullet; parse normally.
              (progn (goto-char start)
                     (proof-script-generic-parse-cmdend))
            'cmd))
      (if (abella--try-parse-subgoal-spec)
          'cmd
        (proof-script-generic-parse-cmdend)))))

(proof-easy-config 'abella "Abella"
  proof-prog-name abella-prog-name
  proof-terminal-string "."
  proof-script-command-end-regexp "[^.]\\.\\([ \t\n]\\|%\\|/\\*\\|$\\)"
  proof-script-comment-start "%"
  proof-script-comment-end ""
  proof-script-comment-start-regexp "%\\|/\\*"
  proof-script-comment-end-regexp "\\*/\\|\n"
  proof-script-fly-past-comments t
  proof-script-parse-function #'abella-script-parse-function
  proof-script-syntax-table-entries abella-syntax-table-entries
  proof-shell-syntax-table-entries abella-syntax-table-entries
  proof-script-font-lock-keywords abella-font-lock-keywords
  proof-shell-font-lock-keywords abella-font-lock-keywords
  proof-goals-font-lock-keywords abella-goals-font-lock-keywords
  proof-response-font-lock-keywords abella-response-font-lock-keywords
  proof-goal-command-regexp proof-no-regexp
  proof-save-command-regexp proof-no-regexp
  proof-find-and-forget-fn #'abella-find-and-forget
  proof-shell-annotated-prompt-regexp "^.* < $"
  ;; Match a whole sequent (context through the rule line) in one go.
  ;; Other subgoals start with "Subgoal N is:" and have no rule line.
  proof-shell-start-goals-regexp
  "^\\(?:Variables:\\|Subgoal [^ \n]*:\\|[^ \t\n]+ : \\)\\(?:[^\n]*\n\\)*=+$\\|^=+$\\|^Subgoal completed\\. Focus next subgoal with bullet \\S-+ ([0-9]+ subgoals? remaining)\\."
  proof-shell-end-goals-regexp "^Proof \\(?:completed\\|ABORTED\\)\\b"
  proof-shell-proof-completed-regexp "Proof \\(?:completed\\|ABORTED\\)\\b"
  proof-shell-error-regexp
  "^\\(?:Error:\\|Parse error\\|Syntax error\\|Typing error\\|Unification error\\|Unknown error\\|Module parameter .* cannot be instantiated\\|Proof NOT Completed\\.\\)"
  proof-shell-handle-output-system-specific #'abella-shell-handle-output
  proof-shell-quit-cmd "Quit."
  proof-shell-restart-cmd "#reset."
  proof-shell-strip-crs-from-input nil
  proof-shell-unicode t
  proof-assistant-home-page "https://abella-prover.org")

(defun abella-mode-setup ()
  "Set buffer-local defaults for `abella-mode'."
  (setq-local indent-line-function #'indent-relative))

(add-hook 'abella-mode-hook #'abella-mode-setup)

(provide 'abella)

;;; abella.el ends here
