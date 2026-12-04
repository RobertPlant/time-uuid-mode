;;; time-uuid-mode-test.el --- Tests for time-uuid-mode  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Robert Plant

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;;; Commentary:

;; Run with:
;;
;;   make test
;;
;; or directly:
;;
;;   emacs -Q --batch -L . -L test \
;;     -l test/time-uuid-mode-test.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'seq)
(require 'time-uuid-mode)

;; The decoder formats in the local zone, so the fixed vectors below only
;; hold if the zone is pinned.  Do it once, at load, for the whole suite.
(setenv "TZ" "UTC")

(defconst time-uuid-mode-test--uuid "8757c000-b0dd-11ee-89ab-0123456789ab"
  "A v1 UUID whose embedded time is 2024-01-12T00:00:00Z.")

(defconst time-uuid-mode-test--iso "2024-01-12T00:00:00"
  "The decoding of `time-uuid-mode-test--uuid'.")

(defconst time-uuid-mode-test--label "  2024-01-12 00:00:00 "
  "The label for `time-uuid-mode-test--uuid' with time-ago off.
A space to part it from the text, then the padded, coloured block.")

(defmacro time-uuid-mode-test--with-buffer (text &rest body)
  "Run BODY in a temp buffer holding TEXT, point at `point-min'.
Overlays and any preview timers are torn down afterwards so tests
cannot leak state into one another."
  (declare (indent 1) (debug (form body)))
  `(unwind-protect
       (with-temp-buffer
         (insert ,text)
         (goto-char (point-min))
         ,@body)
     (time-uuid-mode-remove-all-overlays)
     (dolist (timer timer-list)
       (when (eq (timer--function timer) #'delete-overlay)
         (cancel-timer timer)))))

(defun time-uuid-mode-test--list-labels ()
  "Return the overlay strings painted in the buffer, in buffer order."
  (let* ((overlays (seq-sort (lambda (a b) (< (overlay-start a) (overlay-start b)))
                             (overlays-in (point-min) (point-max))))
         (after-strings (remq nil (mapcar (lambda (overlay) (overlay-get overlay 'after-string))
                                          overlays))))
    (mapcar #'substring-no-properties after-strings)))

(defun time-uuid-mode-test--describe-ago (seconds-ago)
  "Return the time-ago phrase for a timestamp SECONDS-AGO in the past."
  (time-uuid-mode-describe-time-ago (time-subtract (current-time) seconds-ago)))

(ert-deftest time-uuid-mode-test-decodes-known-uuid ()
  "A v1 UUID decodes to the timestamp packed into its first three fields."
  (should (equal (time-uuid-mode-format-uuid-time time-uuid-mode-test--uuid)
                 time-uuid-mode-test--iso)))

(ert-deftest time-uuid-mode-test-decode-ignores-clock-and-node ()
  "Only time-low, time-mid and time-high feed the timestamp."
  (should (equal (time-uuid-mode-format-uuid-time
                  "8757c000-b0dd-11ee-bfff-ffffffffffff")
                 time-uuid-mode-test--iso)))

(ert-deftest time-uuid-mode-test-decode-is-case-insensitive-on-digits ()
  "Uppercase hex decodes the same as lowercase."
  (should (equal (time-uuid-mode-format-uuid-time
                  (upcase time-uuid-mode-test--uuid))
                 time-uuid-mode-test--iso)))

(ert-deftest time-uuid-mode-test-decode-crosses-the-32-bit-boundary ()
  "time-low wrapping into time-mid must not lose the carry.
The UUID epoch is 1582; these timestamps are far wider than 32 bits,
so a decoder that truncates anywhere shows a wildly wrong year."
  (should (equal (time-uuid-mode-format-uuid-time
                  "ffffffff-b0dd-11ee-89ab-0123456789ab")
                 "2024-01-12T00:03:22"))
  ;; One 100ns tick later, with the carry landing in time-mid: a decoder
  ;; that truncates puts these two decades apart.
  (should (equal (time-uuid-mode-format-uuid-time
                  "00000000-b0de-11ee-89ab-0123456789ab")
                 "2024-01-12T00:03:22")))

(ert-deftest time-uuid-mode-test-regexp-matches-v1 ()
  "The regexp finds a v1 UUID embedded in surrounding text."
  (should (string-match time-uuid-mode-regexp
                        (concat "id=" time-uuid-mode-test--uuid ",")))
  (should (equal (match-string 0 (concat "id=" time-uuid-mode-test--uuid ","))
                 time-uuid-mode-test--uuid)))

(ert-deftest time-uuid-mode-test-regexp-rejects-other-versions ()
  "v4 UUIDs carry no timestamp, so they must not be matched."
  (should-not (string-match time-uuid-mode-regexp
                            "8757c000-b0dd-41ee-89ab-0123456789ab")))

(ert-deftest time-uuid-mode-test-regexp-rejects-bad-variant ()
  "The variant nibble must be one of 8, 9, a or b."
  (should-not (string-match time-uuid-mode-regexp
                            "8757c000-b0dd-11ee-79ab-0123456789ab")))

(ert-deftest time-uuid-mode-test-overlays-every-uuid ()
  "Each matching UUID gets its own end-of-line label."
  (time-uuid-mode-test--with-buffer
      (concat time-uuid-mode-test--uuid "\n" time-uuid-mode-test--uuid "\n")
    (let ((time-uuid-mode-time-ago-flag nil))
      (time-uuid-mode-overlay-all-uuid-v1s)
      (should (equal (time-uuid-mode-test--list-labels)
                     (list time-uuid-mode-test--label
                           time-uuid-mode-test--label))))))

(ert-deftest time-uuid-mode-test-overlay-includes-time-ago-when-enabled ()
  "With the flag on, the label carries the relative time too."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (let ((time-uuid-mode-time-ago-flag t))
      (time-uuid-mode-overlay-all-uuid-v1s)
      (should (string-prefix-p "  2024-01-12 00:00:00 - " (car (time-uuid-mode-test--list-labels))))
      (should (string-suffix-p " days ago " (car (time-uuid-mode-test--list-labels)))))))

(ert-deftest time-uuid-mode-test-label-is-one-coloured-block ()
  "Everything after the separating space has the label face, spaces included."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (let ((time-uuid-mode-time-ago-flag t))
      (time-uuid-mode-overlay-all-uuid-v1s)
      (let ((label (overlay-get (car time-uuid-mode-stamp-overlays) 'after-string)))
        (should-not (get-text-property 0 'face label))
        (should-not (text-property-not-all 1 (length label) 'face 'time-uuid-mode-label label))))))

(ert-deftest time-uuid-mode-test-label-follows-the-time-format ()
  "`time-uuid-mode-time-format' sets how the time in the label is written."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (let ((time-uuid-mode-time-ago-flag nil)
          (time-uuid-mode-time-format "%FT%T"))
      (time-uuid-mode-overlay-all-uuid-v1s)
      (should (equal (time-uuid-mode-test--list-labels)
                     (list (concat "  " time-uuid-mode-test--iso " ")))))))

(ert-deftest time-uuid-mode-test-matches-uppercase-without-case-folding ()
  "Uppercase UUIDs are labelled and previewed with `case-fold-search' off.
The regexp used to be lowercase only, so it leaned on the buffer folding case.
The variant is a letter here, so its character class is covered too."
  (time-uuid-mode-test--with-buffer "8757C000-B0DD-11EE-B9AB-0123456789AB"
    (let ((case-fold-search nil)
          (time-uuid-mode-time-ago-flag nil))
      (time-uuid-mode-overlay-all-uuid-v1s)
      (should (equal (time-uuid-mode-test--list-labels)
                     (list time-uuid-mode-test--label)))
      (time-uuid-mode-remove-all-overlays)
      (goto-char (+ (point-min) 4))
      (time-uuid-mode-preview-formatted-time)
      (should (equal (time-uuid-mode-test--list-labels)
                     (list time-uuid-mode-test--label))))))

(ert-deftest time-uuid-mode-test-overlay-skips-non-v1 ()
  "A buffer with no v1 UUID gets no overlays."
  (time-uuid-mode-test--with-buffer "8757c000-b0dd-41ee-89ab-0123456789ab\n"
    (time-uuid-mode-overlay-all-uuid-v1s)
    (should (equal (time-uuid-mode-test--list-labels) nil))))

(ert-deftest time-uuid-mode-test-repaint-does-not-accumulate ()
  "Painting twice replaces the overlays rather than stacking them.
The mode repaints from `post-command-hook', so a leak here grows
without bound as the user types."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (time-uuid-mode-overlay-all-uuid-v1s)
    (time-uuid-mode-overlay-all-uuid-v1s)
    (should (= 1 (length time-uuid-mode-stamp-overlays)))
    (should (= 1 (length (time-uuid-mode-test--list-labels))))))

(ert-deftest time-uuid-mode-test-disabling-the-mode-clears-overlays ()
  "Turning the mode off removes what it painted."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (time-uuid-mode 1)
    (should (memq #'time-uuid-mode-overlay-all-uuid-v1s
                  (buffer-local-value 'post-command-hook (current-buffer))))
    (time-uuid-mode-overlay-all-uuid-v1s)
    (should (time-uuid-mode-test--list-labels))
    (time-uuid-mode -1)
    (should (equal (time-uuid-mode-test--list-labels) nil))
    (should-not (memq #'time-uuid-mode-overlay-all-uuid-v1s
                      (buffer-local-value 'post-command-hook (current-buffer))))))

(ert-deftest time-uuid-mode-test-mode-repaints-on-scroll ()
  "The mode hooks `window-scroll-functions' in this buffer only, and unhooks it.
`post-command-hook' still sees the old `window-start' after a jump like
`end-of-buffer', so without the scroll hook the new rows go unlabelled."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (time-uuid-mode 1)
    (should (memq #'time-uuid-mode-overlay-all-uuid-v1s
                  (buffer-local-value 'window-scroll-functions (current-buffer))))
    (should-not (memq #'time-uuid-mode-overlay-all-uuid-v1s
                      (default-value 'window-scroll-functions)))
    (time-uuid-mode -1)
    (should-not (memq #'time-uuid-mode-overlay-all-uuid-v1s
                      (buffer-local-value 'window-scroll-functions (current-buffer))))))

(ert-deftest time-uuid-mode-test-scan-leaves-point-alone ()
  "Painting runs after every command, so it must not move the cursor."
  (time-uuid-mode-test--with-buffer (concat "id: " time-uuid-mode-test--uuid "\n")
    (forward-char 2)
    (time-uuid-mode-overlay-all-uuid-v1s)
    (should (= (point) (+ (point-min) 2)))))

(ert-deftest time-uuid-mode-test-buffers-keep-their-own-overlays ()
  "Repainting or killing one buffer leaves another buffer's labels alone.
The overlay list used to be global, so typing in one buffer wiped every
other buffer's labels."
  (let ((first-buffer (generate-new-buffer "a"))
        (second-buffer (generate-new-buffer "b")))
    (unwind-protect
        (progn
          (dolist (buffer (list first-buffer second-buffer))
            (with-current-buffer buffer
              (insert time-uuid-mode-test--uuid)
              (time-uuid-mode-overlay-all-uuid-v1s)))
          (kill-buffer second-buffer)
          (with-current-buffer first-buffer
            (should (= 1 (length (time-uuid-mode-test--list-labels))))))
      (kill-buffer first-buffer)
      (when (buffer-live-p second-buffer) (kill-buffer second-buffer)))))

(ert-deftest time-uuid-mode-test-paints-from-window-start ()
  "With the buffer in a window, text above `window-start' is not searched."
  (let ((buffer (generate-new-buffer "w"))
        (window (selected-window))
        (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (with-current-buffer buffer
          (insert time-uuid-mode-test--uuid "\n"
                  "8757c000-b0dd-11ee-89ab-0123456789ac\n")
          (set-window-buffer window buffer)
          (set-window-start window (line-beginning-position 0))
          (time-uuid-mode-overlay-all-uuid-v1s)
          (should (= 1 (length (time-uuid-mode-test--list-labels)))))
      (set-window-buffer window old-buffer)
      (kill-buffer buffer))))

(ert-deftest time-uuid-mode-test-time-ago-units ()
  "Each unit is picked at its own threshold and pluralised."
  (should (equal (time-uuid-mode-test--describe-ago 30) "Less than a minute ago"))
  (should (equal (time-uuid-mode-test--describe-ago 60) "1 minute ago"))
  (should (equal (time-uuid-mode-test--describe-ago (* 5 60)) "5 minutes ago"))
  (should (equal (time-uuid-mode-test--describe-ago 3600) "1 hour ago"))
  (should (equal (time-uuid-mode-test--describe-ago (* 3 3600)) "3 hours ago"))
  (should (equal (time-uuid-mode-test--describe-ago 86400) "1 day ago"))
  (should (equal (time-uuid-mode-test--describe-ago (* 9 86400)) "9 days ago")))

(ert-deftest time-uuid-mode-test-time-ago-is-unsigned ()
  "The difference is taken as an absolute value, so future stamps read \"ago\".
Documenting the current behaviour: v1 UUIDs from a clock running ahead
would otherwise produce a negative count."
  (should (equal (time-uuid-mode-test--describe-ago (- (* -2 86400) 10)) "2 days ago")))

(ert-deftest time-uuid-mode-test-preview-labels-uuid-at-point ()
  "The preview command labels the UUID under the cursor."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (goto-char (+ (point-min) 4))
    (time-uuid-mode-preview-formatted-time)
    (should (equal (time-uuid-mode-test--list-labels)
                   (list time-uuid-mode-test--label)))))

(ert-deftest time-uuid-mode-test-preview-labels-the-region ()
  "With a region active, the preview reads the UUID from the region.
Point sits on the UUID too, so `thing-at-point' is stubbed out to show
the region is what gets read."
  (time-uuid-mode-test--with-buffer (concat "id: " time-uuid-mode-test--uuid)
    (let ((transient-mark-mode t))
      (set-mark (+ (point-min) 4))
      (goto-char (point-max))
      (activate-mark)
      (cl-letf (((symbol-function 'thing-at-point) #'ignore))
        (time-uuid-mode-preview-formatted-time))
      (should (equal (time-uuid-mode-test--list-labels)
                     (list time-uuid-mode-test--label))))))

(ert-deftest time-uuid-mode-test-preview-rejects-a-region-with-more-than-a-uuid ()
  "A region holding a UUID and other text is a `user-error', not a wrong date."
  (time-uuid-mode-test--with-buffer (concat "id: " time-uuid-mode-test--uuid ",")
    (let ((transient-mark-mode t))
      (set-mark (point-min))
      (goto-char (point-max))
      (activate-mark)
      (should-error (time-uuid-mode-preview-formatted-time) :type 'user-error))))

(ert-deftest time-uuid-mode-test-preview-cleans-up-after-five-seconds ()
  "The preview label is deleted by a one-shot timer five seconds later."
  (time-uuid-mode-test--with-buffer time-uuid-mode-test--uuid
    (goto-char (+ (point-min) 4))
    (time-uuid-mode-preview-formatted-time)
    (let* ((timers (seq-filter (lambda (timer) (eq (timer--function timer) #'delete-overlay))
                               timer-list))
           (timer (car timers))
           (seconds-left (float-time (time-subtract (timer--time timer) (current-time)))))
      (should (= 1 (length timers)))
      (should-not (timer--repeat-delay timer))
      (should (< 4 seconds-left 5.01))
      (apply (timer--function timer) (timer--args timer))
      (should (equal (time-uuid-mode-test--list-labels) nil)))))

(ert-deftest time-uuid-mode-test-preview-rejects-non-uuids ()
  "No UUID at point, a v4 UUID, or a short region is a `user-error'.
A v4 UUID used to decode to a confident but meaningless date, and the
other two signalled raw type errors."
  (time-uuid-mode-test--with-buffer "hello"
    (should-error (time-uuid-mode-preview-formatted-time) :type 'user-error))
  (time-uuid-mode-test--with-buffer "8757c000-b0dd-41ee-89ab-0123456789ab"
    (goto-char (+ (point-min) 4))
    (should-error (time-uuid-mode-preview-formatted-time) :type 'user-error)
    (should (equal (time-uuid-mode-test--list-labels) nil)))
  (time-uuid-mode-test--with-buffer "abc"
    (let ((transient-mark-mode t))
      (set-mark (point-min))
      (goto-char (+ (point-min) 2))
      (activate-mark)
      (should-error (time-uuid-mode-preview-formatted-time) :type 'user-error))))

(ert-deftest time-uuid-mode-test-old-names-still-work ()
  "The names from before 0.0.5 are obsolete aliases, so callers keep working."
  (with-no-warnings
    (should (equal (time-uuid-mode-uuid-to-iso8601 time-uuid-mode-test--uuid)
                   time-uuid-mode-test--iso))
    (should (equal (time-uuid-mode-time-ago (time-subtract (current-time) 60))
                   "1 minute ago"))))

(provide 'time-uuid-mode-test)
;;; time-uuid-mode-test.el ends here
