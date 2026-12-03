(require 'cl-lib)

(defun current/-root ()
  (projectile-project-root (pwd)))

(defmacro with-root (&rest body)
  `(let ((default-directory (current/-root)))
     ,@body))

(defun current/compile-release ()
  (interactive)
  (with-root
   (compile "make debug")))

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
   (compile (concat "make debug && ./.build/debug/dreamc " cmd-arg))))

(defun current/run-release (cmd-arg)
  (interactive "sCommand Line Arguments: ")
  (with-root
   (compile (concat "make release && ./.build/debug/dreamc " cmd-arg))))

(defun current/run-test ()
  (interactive)
  (with-root
   (compile "make test")))

(defun current/cloc ()
  (interactive)
  (with-root
   (compile "cloc .")))
