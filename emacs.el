(require 'cl-lib)

(defun current/-root ()
  (projectile-project-root (pwd)))

(defmacro with-root (&rest body)
  `(let ((default-directory (current/-root)))
     ,@body))

;; Runs a command under GNU time and prints the wall-clock time and the peak
;; memory (maximum resident set size) in megabytes once it ends. The exit status
;; of the command is kept.
(defun current/-measured (command)
  (concat "/usr/bin/time -f '%e %M' -o .build/measure.txt " command
          "; status=$?; "
          "awk '{ printf \"\\ntime: %.3f s, max memory: %.2f MB\\n\", $1, $2 / 1024 }' .build/measure.txt; "
          "exit $status"))

(defun current/compile-release ()
  (interactive)
  (with-root
   (compile "make release")))

(defun current/compile-debug ()
  (interactive)
  (with-root
   (compile "make debug")))

(defun current/run (cmd-arg)
  (interactive "sCommand Line Arguments: ")
  (current/run-debug cmd-arg))

(defun current/run-debug (cmd-arg)
  (interactive "sCommand Line Arguments: ")
  (with-root
   (compile (concat "make debug && mkdir -p .build && "
                    (current/-measured (concat "./.build/debug/dreamc " cmd-arg))))))

(defun current/run-release (cmd-arg)
  (interactive "sCommand Line Arguments: ")
  (with-root
   (compile (concat "make release && mkdir -p .build && "
                    (current/-measured (concat "./.build/release/dreamc " cmd-arg))))))

(defun current/run-test ()
  (interactive)
  (with-root
   (compile "make test")))

(defun current/cloc ()
  (interactive)
  (with-root
   (compile "cloc .")))
