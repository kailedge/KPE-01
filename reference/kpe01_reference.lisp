;;;; KPE-01 ISA v3 independent cycle-level reference model.
;;;;
;;;; This file is written from docs/isa.md and docs/architecture.md. It does not
;;;; import, translate or link anything produced by the RTL or the assembler:
;;;; the instruction decoder, the sequencer and the pin logic are implemented
;;;; here from the document.
;;;;
;;;; One TICK is one rising clock edge. Every value read inside TICK is the
;;;; pre-edge value, and every update is committed together at the end, which is
;;;; what non-blocking assignment means in the RTL.
;;;;
;;;; State numbers in the trace are the canonical ISA v3 sequencer states:
;;;;   0 STOP, 1 FETCH, 2 EXEC, 3 WAIT, 4 EDGE, 5 HALT

(declaim (optimize (speed 2) (safety 1)))

(defconstant +depth+ 128)
(defconstant +wdog-default+ #xFFFF)

(defconstant +s-stop+ 0)
(defconstant +s-fetch+ 1)
(defconstant +s-exec+ 2)
(defconstant +s-wait+ 3)
(defconstant +s-edge+ 4)
(defconstant +s-halt+ 5)

;; Opcodes
(defconstant +op-nop+ 0)
(defconstant +op-wait+ 1)
(defconstant +op-drive+ 2)
(defconstant +op-sample+ 3)
(defconstant +op-branch+ 4)
(defconstant +op-cmp+ 5)
(defconstant +op-halt+ 6)
(defconstant +op-set+ 7)
(defconstant +op-branch-z+ 8)
(defconstant +op-branch-nz+ 9)
(defconstant +op-wait-edge+ 10)
(defconstant +op-pin-mode+ 11)
(defconstant +op-alu-rr+ 12)
(defconstant +op-alu-ri+ 13)
(defconstant +op-wdog+ 14)

;; Bidirectional pin modes
(defconstant +pm-input+ 0)
(defconstant +pm-push-pull+ 1)
(defconstant +pm-open-drain+ 2)

(defstruct (mach (:conc-name m-))
  (mem (make-array +depth+ :element-type '(unsigned-byte 32) :initial-element 0))
  (regs (make-array 8 :element-type '(unsigned-byte 8) :initial-element 0))
  (mode (make-array 8 :element-type '(unsigned-byte 2) :initial-element 0))
  (pc 0)
  (z 0)
  ;; host program port
  (prog-we 0)
  (prog-addr 0)
  (prog-wdata 0)
  (prog-valid-in 0)
  (prog-start 0)
  ;; pin interface
  (pins-in 0)
  (bidir-in 0)
  (pins-out 0)
  (bout 0)
  (boe 0)
  (bod 0)
  ;; synchronizers
  (s1 0) (s2 0) (s-prev 0)
  (b1 0) (b2 0) (b-prev 0)
  ;; sequencer
  (state +s-stop+)
  (halted 1)
  (error 0)
  (valid 0)
  (wait-count 0)
  (edge-timeout 0)
  (edge-pin 0)
  (edge-rising 0)
  (wd-limit +wdog-default+)
  (wd-count 0))

(defun bit-of (n i) (ldb (byte 1 i) n))

(defun edge-pulse (m pin rising)
  "One-cycle transition pulse on the watched channel, using the pre-edge
synchronizer values exactly as the RTL's edge detector does."
  (let* ((i (mod pin 8))
         (now (if (< pin 8) (m-s2 m) (m-b2 m)))
         (was (if (< pin 8) (m-s-prev m) (m-b-prev m)))
         (a (bit-of now i))
         (b (bit-of was i)))
    (if (= rising 1) (and (= a 1) (= b 0)) (and (= a 0) (= b 1)))))

(defun alu-result (op a b)
  "8-bit ALU. OP 0..6 are ADD SUB AND OR XOR SHL SHR; anything else is illegal."
  (case op
    (0 (logand #xFF (+ a b)))
    (1 (logand #xFF (- a b)))
    (2 (logand #xFF (logand a b)))
    (3 (logand #xFF (logior a b)))
    (4 (logand #xFF (logxor a b)))
    (5 (logand #xFF (ash a (logand b 7))))
    (6 (ash a (- (logand b 7))))
    (otherwise 0)))

(defun tick (m)
  "Advance one rising clock edge."
  (let* ((st (m-state m))
         (in-progress (or (= st +s-fetch+) (= st +s-exec+)))
         (limit (m-wd-limit m))
         (wd-trip (and in-progress (/= limit 0) (>= (m-wd-count m) (1- limit))))
         (mem-we (and (= (m-prog-we m) 1) (or (= st +s-stop+) (= st +s-halt+))))
         (word (if (< (m-pc m) (m-valid m)) (aref (m-mem m) (m-pc m)) #xFFFFFFFF))
         (op (ldb (byte 6 26) word))
         (fa (ldb (byte 5 21) word))
         (fb (ldb (byte 5 16) word))
         (aop (ldb (byte 5 11) word))
         (ars2 (ldb (byte 3 8) word))
         (imm (ldb (byte 16 0) word))
         (imm8 (ldb (byte 8 0) word))
         (watch-pin (if (= st +s-edge+) (m-edge-pin m) fa))
         (watch-rising (if (= st +s-edge+) (m-edge-rising m) (bit-of imm 0)))
         (edge-seen (and (< watch-pin 16) (edge-pulse m watch-pin watch-rising)))
         ;; next-state accumulators start at the current value
         (npc (m-pc m))
         (nz (m-z m))
         (nstate st)
         (nhalted (m-halted m))
         (nerror (m-error m))
         (nvalid (m-valid m))
         (nwait (m-wait-count m))
         (nedge (m-edge-timeout m))
         (nedge-pin (m-edge-pin m))
         (nedge-rising (m-edge-rising m))
         (nlimit limit)
         (nwd (m-wd-count m))
         (npins-out (m-pins-out m))
         (nbout (m-bout m))
         (nboe (m-boe m))
         (nbod (m-bod m))
         (nregs (copy-seq (m-regs m)))
         (nmode (copy-seq (m-mode m)))
         (next-pc (1+ (m-pc m))))
    (declare (ignorable nvalid nedge-pin nedge-rising))

    ;; Watchdog counts only cycles spent advancing the program.
    (when (and in-progress (/= limit 0) (not wd-trip))
      (setf nwd (logand #xFFFF (1+ (m-wd-count m)))))

    (cond
      (wd-trip
       (setf nerror 1 nhalted 1 nstate +s-halt+))

      ((and (= (m-prog-start m) 1) (or (= st +s-stop+) (= st +s-halt+)))
       (if (or (= (m-prog-valid-in m) 0) (> (m-prog-valid-in m) +depth+))
           (setf nerror 1 nhalted 1 nstate +s-halt+)
           (setf npc 0
                 nvalid (m-prog-valid-in m)
                 nwd 0 nwait 0 nedge 0
                 nhalted 0 nerror 0 nz 0
                 nstate +s-fetch+)))

      (t
       (case st
         (#.+s-stop+ nil)

         (#.+s-fetch+
          (if (>= (m-pc m) (m-valid m))
              (setf nerror 1 nhalted 1 nstate +s-halt+)
              (setf nstate +s-exec+)))

         (#.+s-exec+
          (let ((legal t))
            (case op
              (#.+op-nop+
               (setf npc next-pc nstate +s-fetch+))

              (#.+op-wait+
               (setf nwait (if (= imm 0) 1 imm)
                     npc next-pc nstate +s-wait+))

              (#.+op-drive+
               (cond
                 ((< fa 8)
                  (setf npins-out
                        (logior (logand npins-out (logand #xFF (lognot (ash 1 fa))))
                                (ash (bit-of imm 0) fa))
                        npc next-pc nstate +s-fetch+))
                 ((< fa 16)
                  (let ((i (- fa 8)))
                    (if (= (aref (m-mode m) i) +pm-input+)
                        (setf legal nil)
                    (if (= (aref (m-mode m) i) +pm-open-drain+)
                        (setf nbod (logior (logand nbod (logand #xFF (lognot (ash 1 i))))
                                           (ash 1 i))
                              nbout (logand nbout (logand #xFF (lognot (ash 1 i))))
                              nboe (if (= (bit-of imm 0) 1)
                                       (logand nboe (logand #xFF (lognot (ash 1 i))))
                                       (logior nboe (ash 1 i)))
                              npc next-pc nstate +s-fetch+)
                        (setf nbod (logand nbod (logand #xFF (lognot (ash 1 i))))
                              nbout (logior (logand nbout (logand #xFF (lognot (ash 1 i))))
                                            (ash (bit-of imm 0) i))
                              nboe (logior nboe (ash 1 i))
                              npc next-pc nstate +s-fetch+)))))
                 (t (setf legal nil)))
               (unless legal (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-sample+
               (if (and (< fa 16) (< fb 8))
                   (let* ((src (if (< fa 8) (m-s2 m) (m-b2 m)))
                          (v (bit-of src (mod fa 8)))
                          (old (aref (m-regs m) fb)))
                     (setf (aref nregs fb) (logior (logand old #xFE) v)
                           npc next-pc nstate +s-fetch+))
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-branch+
               (if (< imm (m-valid m))
                   (setf npc imm nstate +s-fetch+)
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-cmp+
               (if (< fb 8)
                   (setf nz (if (= (aref (m-regs m) fb) imm8) 1 0)
                         npc next-pc nstate +s-fetch+)
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-halt+
               (setf nhalted 1 nstate +s-halt+))

              (#.+op-set+
               (if (< fb 8)
                   (setf (aref nregs fb) imm8
                         npc next-pc nstate +s-fetch+)
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              ((#.+op-branch-z+ #.+op-branch-nz+)
               (let ((take (if (= op +op-branch-z+) (= (m-z m) 1) (= (m-z m) 0))))
                 (if take
                     (if (< imm (m-valid m))
                         (setf npc imm nstate +s-fetch+)
                         (setf nerror 1 nhalted 1 nstate +s-halt+))
                     (setf npc next-pc nstate +s-fetch+))))

              (#.+op-wait-edge+
               (if (< fa 16)
                   (setf nedge (ash imm -1)
                         nedge-pin fa
                         nedge-rising (bit-of imm 0)
                         npc next-pc nstate +s-edge+)
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-pin-mode+
               (if (and (< fa 8) (<= (logand imm #x3) 2))
                   (let ((mo (logand imm #x3)))
                     (setf (aref nmode fa) mo
                           nbod (if (= mo +pm-open-drain+)
                                    (logior nbod (ash 1 fa))
                                    (logand nbod (logand #xFF (lognot (ash 1 fa)))))
                           nboe (if (= mo +pm-input+)
                                    (logand nboe (logand #xFF (lognot (ash 1 fa))))
                                    nboe)
                           npc next-pc nstate +s-fetch+))
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-alu-rr+
               (if (and (< fa 8) (< fb 8) (< aop 7) (= imm8 0))
                   (let* ((a (aref (m-regs m) fa))
                          (b (aref (m-regs m) ars2))
                          (y (alu-result aop a b)))
                     (setf (aref nregs fb) y
                           nz (if (= y 0) 1 0)
                           npc next-pc nstate +s-fetch+))
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-alu-ri+
               (if (and (< fa 8) (< fb 8) (< aop 7) (= ars2 0))
                   (let* ((a (aref (m-regs m) fa))
                          (y (alu-result aop a imm8)))
                     (setf (aref nregs fb) y
                           nz (if (= y 0) 1 0)
                           npc next-pc nstate +s-fetch+))
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (#.+op-wdog+
               (if (and (= fa 0) (= fb 0))
                   (setf nlimit imm nwd 0
                         npc next-pc nstate +s-fetch+)
                   (setf nerror 1 nhalted 1 nstate +s-halt+)))

              (otherwise
               (setf nerror 1 nhalted 1 nstate +s-halt+)))))

         (#.+s-wait+
          (if (<= (m-wait-count m) 1)
              (setf nwait 0 nstate +s-fetch+)
              (setf nwait (1- (m-wait-count m)))))

         (#.+s-edge+
          (cond
            (edge-seen
             (setf nz 0 nedge 0 nstate +s-fetch+))
            ((/= (m-edge-timeout m) 0)
             (if (= (m-edge-timeout m) 1)
                 (setf nedge 0 nz 1 nstate +s-fetch+)
                 (setf nedge (1- (m-edge-timeout m)))))))

         (#.+s-halt+
          (setf nhalted 1))

         (otherwise
          (setf nerror 1 nhalted 1 nstate +s-halt+)))))

    ;; ---- commit: the program write lands with everything else ----
    (when mem-we
      (setf (aref (m-mem m) (m-prog-addr m)) (m-prog-wdata m)))

    (setf (m-pc m) npc
          (m-z m) nz
          (m-state m) nstate
          (m-halted m) nhalted
          (m-error m) nerror
          (m-valid m) nvalid
          (m-wait-count m) nwait
          (m-edge-timeout m) nedge
          (m-edge-pin m) nedge-pin
          (m-edge-rising m) nedge-rising
          (m-wd-limit m) nlimit
          (m-wd-count m) nwd
          (m-pins-out m) npins-out
          (m-bout m) nbout
          (m-boe m) nboe
          (m-bod m) nbod)
    (replace (m-regs m) nregs)
    (replace (m-mode m) nmode)

    ;; ---- synchronizers ----
    ;; All three stages shift together: the old stage-1 value enters stage 2
    ;; and the old stage-2 value enters the previous-level register.
    (let ((o1 (m-s1 m)) (o2 (m-s2 m)) (ob1 (m-b1 m)) (ob2 (m-b2 m)))
      (setf (m-s1 m) (m-pins-in m)
            (m-s2 m) o1
            (m-s-prev m) o2
            (m-b1 m) (m-bidir-in m)
            (m-b2 m) ob1
            (m-b-prev m) ob2))
    m))

(defun reset-machine (m)
  (fill (m-mem m) 0)
  (fill (m-regs m) 0)
  (fill (m-mode m) 0)
  (setf (m-pc m) 0 (m-z m) 0
        (m-pins-out m) 0 (m-bout m) 0 (m-boe m) 0 (m-bod m) 0
        (m-s1 m) 0 (m-s2 m) 0 (m-s-prev m) 0
        (m-b1 m) 0 (m-b2 m) 0 (m-b-prev m) 0
        (m-state m) +s-stop+ (m-halted m) 1 (m-error m) 0
        (m-valid m) 0 (m-wait-count m) 0 (m-edge-timeout m) 0
        (m-edge-pin m) 0 (m-edge-rising m) 0
        (m-wd-limit m) +wdog-default+ (m-wd-count m) 0
        (m-prog-we m) 0 (m-prog-addr m) 0 (m-prog-wdata m) 0
        (m-prog-valid-in m) 0 (m-prog-start m) 0
        (m-pins-in m) 0 (m-bidir-in m) 0)
  m)

;;; ------------------------------------------------------------------
;;; Case driver: reads a case directory and writes model.trace.
;;; ------------------------------------------------------------------

(defun read-lines (path)
  (with-open-file (f path :direction :input)
    (loop for line = (read-line f nil nil)
          while line
          for trimmed = (string-trim '(#\Space #\Tab #\Return) line)
          unless (or (zerop (length trimmed))
                     (char= (char trimmed 0) #\#))
            collect trimmed)))

(defun read-meta (path)
  (let ((h (make-hash-table :test 'equal)))
    (dolist (line (read-lines path))
      (let* ((sp (position #\Space line))
             (k (subseq line 0 sp))
             (v (string-trim '(#\Space) (subseq line (1+ sp)))))
        (setf (gethash k h) (parse-integer v :junk-allowed t))))
    h))

(defun regs-hex (m)
  (with-output-to-string (s)
    (loop for i from 7 downto 0
          do (format s "~2,'0X" (aref (m-regs m) i)))))

(defun trace-line (out cycle m)
  (format out "~D pc=~2,'0X regs=~A z=~D out=~2,'0X bout=~2,'0X oe=~2,'0X od=~2,'0X halted=~D error=~D state=~D wd=~4,'0X~%"
          cycle (m-pc m) (regs-hex m) (m-z m)
          (m-pins-out m) (m-bout m) (m-boe m) (m-bod m)
          (m-halted m) (m-error m) (m-state m) (m-wd-count m)))

(defun run-case (dir)
  (let* ((words (mapcar (lambda (l) (parse-integer l :radix 16))
                        (read-lines (merge-pathnames "prog.hex" (concatenate 'string dir "/")))))
         (inputs (mapcar (lambda (l)
                           (let* ((sp (position #\Space l))
                                  (a (subseq l 0 sp))
                                  (b (string-trim '(#\Space) (subseq l (1+ sp)))))
                             (cons (parse-integer a :radix 16)
                                   (parse-integer b :radix 16))))
                         (read-lines (merge-pathnames "inputs.txt" (concatenate 'string dir "/")))))
         (meta (read-meta (merge-pathnames "meta.txt" (concatenate 'string dir "/"))))
         (valid (gethash "valid_words" meta))
         (max-cycles (gethash "max_cycles" meta))
         (reset-cycles (gethash "reset_cycles" meta))
         (start-delay (gethash "start_delay" meta))
         (m (make-mach)))
    (reset-machine m)
    ;; reset cycles: asynchronous reset holds the machine cleared
    (dotimes (i reset-cycles) (tick m))
    ;; one cycle with reset released
    (tick m)
    ;; program load, one word per cycle
    (loop for w in words for i from 0
          do (setf (m-prog-we m) 1 (m-prog-addr m) i (m-prog-wdata m) w)
             (tick m))
    (setf (m-prog-we m) 0 (m-prog-addr m) 0 (m-prog-wdata m) 0)
    (setf (m-prog-valid-in m) valid)
    (dotimes (i start-delay) (tick m))
    (setf (m-prog-start m) 1)
    (tick m)
    (setf (m-prog-start m) 0)
    (with-open-file (out (merge-pathnames "model.trace" (concatenate 'string dir "/"))
                         :direction :output :if-exists :supersede)
      (dotimes (cycle max-cycles)
        (let ((inp (nth cycle inputs)))
          (setf (m-pins-in m) (if inp (car inp) 0)
                (m-bidir-in m) (if inp (cdr inp) 0)))
        (tick m)
        (trace-line out cycle m))))
  t)

(let ((dirs (loop for a in (rest sb-ext:*posix-argv*)
                      when (probe-file (concatenate 'string a "/prog.hex"))
                        collect a)))
  (if (null dirs)
      (progn (format *error-output* "usage: kpe01_reference.lisp <case_dir>...~%")
             (sb-ext:exit :code 2))
      (progn (dolist (d dirs) (run-case d))
             (sb-ext:exit :code 0))))
