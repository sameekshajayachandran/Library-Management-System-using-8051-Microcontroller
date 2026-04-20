;====================================================================
; Library Management System - Book DBMS
; MCU    : P89V51RD2 (8052-compatible)
; Crystal: 11.0592 MHz
; UART   : Mode 1, 9600 Baud
;          Timer 1 Mode 2, SMOD=0, TH1=0FDH
; Tool   : Keil uVision A51
;
; Memory layout:
;   00H-07H : Register bank 0 (R0-R7, default)
;   08H-0FH : Variable area (bank 1 space)
;   10H-A5H : Book records (30 x 5 = 150 bytes)
;   A8H-CBH : Student records (4 x 9 = 36 bytes)
;   CCH-FFH : Stack space (SP init = CCH, grows upward)
;====================================================================

;---- Storage constants ----
MAX_BOOKS    EQU  30
REC_SIZE     EQU  5
REC_BASE     EQU  10H    ; Moved to 10H to prevent collision

;---- Status codes ----
AVAIL_ST     EQU  00H
ISSUED_ST    EQU  01H
DELETED_ST   EQU  0FFH

;---- Internal RAM direct-address variables ----
BOOK_CNT     EQU  08H    ; slots in use (includes deleted slots)
TEMP_ID      EQU  09H    ; book ID for current operation
FOUND_FLAG   EQU  0AH    ; 01H=found, 00H=not found
TEMP_BYTE    EQU  0BH    ; general scratch byte
FINE_CTR     EQU  0CH    ; global cumulative borrow counter
    
;---- Student Storage Constants ----
MAX_STUDENTS EQU  4
STUD_REC_SIZE EQU 9
STUD_BASE    EQU  0A8H   ; Moved to A8H to prevent collision

; Student Record Format (9 bytes):
;   +0 : Student ID
;   +1 : Fine Amount (in Rupees/Dollars)
;   +2 : Current Borrowed Count (Max 6)
;   +3 to +8 : Array of Borrowed Book IDs

;---- Additional Variables (Internal RAM) ----
TEMP_STUD_ID EQU  0DH    ; Holds student ID during operations
TEMP_BOOK_ID EQU  0EH    ; Holds book ID during operations
DAYS_LATE    EQU  0FH    ; Temporary storage for fine calculation

;====================================================================
            ORG  0000H
            LJMP START

            ORG  0030H
;====================================================================
; START : initialise stack, variables, UART, then enter main loop
;====================================================================
START:
            MOV  SP,         #0CCH  ; Safe stack location
            MOV  BOOK_CNT,   #00H
            MOV  TEMP_ID,    #00H
            MOV  FOUND_FLAG, #00H
            MOV  TEMP_BYTE,  #00H
            MOV  FINE_CTR,   #00H
            ACALL UART_INIT
            ACALL INIT_STUDENTS
            MOV  DPTR, #MSG_WELCOME
            ACALL SEND_STRING
			LJMP MAIN_LOOP
            
;====================================================================
; INIT_STUDENTS : Set up 4 default students with IDs 1, 2, 3, 4
;====================================================================
INIT_STUDENTS:
            MOV  R1, #STUD_BASE
            MOV  R2, #01H         ; Starting Student ID = 1
            MOV  R6, #MAX_STUDENTS
IS_LOOP:
            MOV A, R2      ; Move the ID from R2 into the Accumulator
            MOV @R1, A     ; Move it from the Accumulator into the RAM slot  
            INC  R1
            MOV  @R1, #00H        ; Fine = 0
            INC  R1
            MOV  @R1, #00H        ; Book Count = 0
            INC  R1
            ; Clear the 6 book slots
            MOV  R3, #06H
IS_CLR_BKS: MOV  @R1, #00H
            INC  R1
            DJNZ R3, IS_CLR_BKS
            INC  R2               ; Next ID
            DJNZ R6, IS_LOOP
            RET

;====================================================================
; MAIN_LOOP : show menu, dispatch on single-character option
;====================================================================
MAIN_LOOP:
            ACALL SHOW_MENU
            ACALL READ_CHAR
            ACALL SEND_CHAR
            ACALL PRINT_NL
            CJNE A, #'1', ML2
            ACALL ADD_BOOK
            SJMP  MAIN_LOOP
ML2:        CJNE A, #'2', ML3
            ACALL VIEW_BOOKS
            SJMP  MAIN_LOOP
ML3:        CJNE A, #'3', ML4
            ACALL SEARCH_BOOK
            SJMP  MAIN_LOOP
ML4:        CJNE A, #'4', ML5
            ACALL ISSUE_BOOK
            SJMP  MAIN_LOOP
ML5:        CJNE A, #'5', ML6
            ACALL RETURN_BOOK
            SJMP  MAIN_LOOP
ML6:        CJNE A, #'6', ML7
            ACALL DELETE_BOOK
            SJMP  MAIN_LOOP
ML7:        CJNE A, #'7', ML8
            ACALL SUMMARY
            SJMP  MAIN_LOOP
ML8:        CJNE A, #'8', ML9
            LJMP EXIT_PROG
ML9:        CJNE A, #'9', ML_INV
            ACALL VIEW_STUDENT
            SJMP MAIN_LOOP
ML_INV:     MOV  DPTR, #MSG_INVALID
            ACALL SEND_STRING
            SJMP  MAIN_LOOP

;====================================================================
; UART_INIT : Serial Mode 1, 9600 baud, Timer 1 Mode 2
;====================================================================
UART_INIT:
            MOV  TMOD, #20H
            MOV  TH1,  #0FDH
            MOV  TL1,  #0FDH
            MOV  PCON, #00H
            SETB TR1
            MOV  SCON, #50H
            CLR  TI
            CLR  RI
            RET

;====================================================================
; SEND_CHAR : transmit byte in A via UART (polling)
;====================================================================
SEND_CHAR:
            CLR  TI
            MOV  SBUF, A
SC_W:       JNB  TI, SC_W
            CLR  TI
            RET

;====================================================================
; SEND_STRING : transmit null-terminated string at DPTR (code space)
;               preserves A on return
;====================================================================
SEND_STRING:
            PUSH ACC
SS_L:       CLR  A
            MOVC A, @A+DPTR
            JZ   SS_X
            ACALL SEND_CHAR
            INC  DPTR
            SJMP SS_L
SS_X:       POP  ACC
            RET

;====================================================================
; READ_CHAR : receive one byte from UART into A (polling)
;====================================================================
READ_CHAR:
            JNB  RI, READ_CHAR
            MOV  A, SBUF
            CLR  RI
            RET

;====================================================================
; READ_NUMBER : read decimal digits until CR; return binary in A
;               echoes each valid digit; accepts 0-99
;               uses R7 as internal accumulator; TEMP_BYTE as scratch
;====================================================================
READ_NUMBER:
            MOV  R7, #00H
RN_L:       ACALL READ_CHAR
            CJNE A, #0DH, RN_NC   ; CR terminates input
            MOV  A, R7
            RET
RN_NC:      CJNE A, #'0', RN_K1   ; test lower bound
            SJMP RN_DIG            ; '0' is valid
RN_K1:      JC   RN_L              ; A < '0', discard
            CJNE A, #'9', RN_K2   ; test upper bound
            SJMP RN_DIG            ; '9' is valid
RN_K2:      JNC  RN_L              ; A > '9', discard
RN_DIG:     ACALL SEND_CHAR        ; echo valid digit
            MOV  TEMP_BYTE, A
            MOV  A, R7
            MOV  B, #10
            MUL  AB                ; A = R7 * 10 (low byte; B ignored)
            MOV  R7, A
            MOV  A, TEMP_BYTE
            CLR  C
            SUBB A, #'0'           ; convert ASCII to 0-9
            ADD  A, R7
            MOV  R7, A
            SJMP RN_L

;====================================================================
; PRINT_NL : transmit CR + LF; preserves A
;====================================================================
PRINT_NL:
            PUSH ACC
            MOV  A, #0DH
            ACALL SEND_CHAR
            MOV  A, #0AH
            ACALL SEND_CHAR
            POP  ACC
            RET

;====================================================================
; PRINT_DEC : print A as 2-digit decimal (00-99); preserves A, B
;====================================================================
PRINT_DEC:
            PUSH ACC
            PUSH B
            MOV  B, #10
            DIV  AB                ; A = tens digit, B = units digit
            ADD  A, #'0'
            ACALL SEND_CHAR
            MOV  A, B
            ADD  A, #'0'
            ACALL SEND_CHAR
            POP  B
            POP  ACC
            RET

;====================================================================
; GET_REC_ADDR : compute record base address
;                R0 = REC_BASE + R6 * REC_SIZE
;                modifies A and B
;====================================================================
GET_REC_ADDR:
            MOV  A, R6
            MOV  B, #REC_SIZE
            MUL  AB                ; A = R6 * 5
            ADD  A, #REC_BASE      
            MOV  R0, A             ; R0 -> internal RAM slot
            RET

;====================================================================
; FIND_BOOK : linear search for TEMP_ID in non-deleted records
;             sets FOUND_FLAG=01H, R6=slot index, R0=record base
;             or  FOUND_FLAG=00H if not found
;====================================================================
FIND_BOOK:
            MOV  FOUND_FLAG, #00H
            MOV  R6, #00H
FB_L:       MOV  A, R6
            CJNE A, BOOK_CNT, FB_C ; reached end of used slots?
            RET                    ; not found
FB_C:       ACALL GET_REC_ADDR     ; R0 = base of slot R6
            MOV  A, @R0            ; Byte 0: Book ID
            CJNE A, TEMP_ID, FB_N  ; ID mismatch -> next
            INC  R0
            MOV  A, @R0            ; Byte 1: Status
            DEC  R0                ; restore R0 to record base
            CJNE A, #DELETED_ST, FB_M ; not deleted -> match
            SJMP FB_N              ; ID matched but deleted, skip
FB_M:       MOV  FOUND_FLAG, #01H  ; found active record
            RET
FB_N:       INC  R6
            SJMP FB_L

;====================================================================
; SHOW_MENU : display the main menu
;====================================================================
SHOW_MENU:
            MOV  DPTR, #MSG_MENU
            ACALL SEND_STRING
            RET

;====================================================================
; ADD_BOOK
;====================================================================
ADD_BOOK:
            MOV  DPTR, #MSG_ENT_ID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_ID, A
            ACALL PRINT_NL
            ; Check storage capacity
            MOV  A, BOOK_CNT
            CJNE A, #MAX_BOOKS, AB_NF
            MOV  DPTR, #MSG_FULL
            ACALL SEND_STRING
            RET
AB_NF:      ; Check for duplicate active record
            ACALL FIND_BOOK
            MOV  A, FOUND_FLAG
            JZ   AB_ND
            MOV  DPTR, #MSG_EXISTS
            ACALL SEND_STRING
            RET
AB_ND:      ; Write new record at next free slot
            MOV  R6, BOOK_CNT
            ACALL GET_REC_ADDR
            MOV  @R0, TEMP_ID      ; Byte 0: Book ID
            INC  R0
            MOV  @R0, #AVAIL_ST    ; Byte 1: Status = Available
            INC  R0
            MOV  @R0, #00H         ; Byte 2: Issue count = 0
            INC  R0
            MOV  @R0, #00H         ; Byte 3: Reserved
            INC  R0
            MOV  @R0, #00H         ; Byte 4: Reserved
            INC  BOOK_CNT
            MOV  DPTR, #MSG_ADDED
            ACALL SEND_STRING
            RET

;====================================================================
; VIEW_BOOKS : display all slots with their status
;====================================================================
VIEW_BOOKS:
            MOV  DPTR, #MSG_VH
            ACALL SEND_STRING
            MOV  A, BOOK_CNT
            JNZ  VB_S
            MOV  DPTR, #MSG_EMPTY
            ACALL SEND_STRING
            RET
VB_S:       MOV  R6, #00H
VB_L:       MOV  A, R6
            CJNE A, BOOK_CNT, VB_C
            RET
VB_C:       ACALL GET_REC_ADDR     ; R0 = record base
            MOV  A, @R0            ; Byte 0: ID
            MOV  TEMP_ID, A
            INC  R0
            MOV  A, @R0            ; Byte 1: Status
            MOV  TEMP_BYTE, A
            INC  R0
            MOV  A, @R0            ; Byte 2: Issue count
            MOV  R5, A             ; save issue count in R5
            MOV  DPTR, #MSG_SLOT
            ACALL SEND_STRING
            MOV  A, R6
            ACALL PRINT_DEC
            MOV  DPTR, #MSG_IDLBL
            ACALL SEND_STRING
            MOV  A, TEMP_ID
            ACALL PRINT_DEC
            MOV  DPTR, #MSG_STLBL
            ACALL SEND_STRING
            MOV  A, TEMP_BYTE
            JZ   VB_AVL
            CJNE A, #ISSUED_ST, VB_CD
            MOV  DPTR, #MSG_ISS_S
            ACALL SEND_STRING
            SJMP VB_IC
VB_CD:      CJNE A, #DELETED_ST, VB_UK
            MOV  DPTR, #MSG_DEL_S
            ACALL SEND_STRING
            SJMP VB_IC
VB_AVL:     MOV  DPTR, #MSG_AVL_S
            ACALL SEND_STRING
            SJMP VB_IC
VB_UK:      MOV  DPTR, #MSG_UNK_S
            ACALL SEND_STRING
VB_IC:      MOV  DPTR, #MSG_ICLBL
            ACALL SEND_STRING
            MOV  A, R5
            ACALL PRINT_DEC
            ACALL PRINT_NL
            INC  R6
            SJMP VB_L

;====================================================================
; SEARCH_BOOK
;====================================================================
SEARCH_BOOK:
            MOV  DPTR, #MSG_ENT_ID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_ID, A
            ACALL PRINT_NL
            ACALL FIND_BOOK
            MOV  A, FOUND_FLAG
            JZ   SB_NF
            MOV  DPTR, #MSG_FOUND
            ACALL SEND_STRING
            MOV  DPTR, #MSG_ATIDX
            ACALL SEND_STRING
            MOV  A, R6
            ACALL PRINT_DEC
            ACALL GET_REC_ADDR     ; R0 = record base (R6 still valid)
            INC  R0                ; R0 -> status byte
            MOV  A, @R0            ; A = status (preserved through SEND_STRING)
            MOV  DPTR, #MSG_STLBL
            ACALL SEND_STRING      ; A restored by SEND_STRING's PUSH/POP
            JZ   SB_AV
            CJNE A, #ISSUED_ST, SB_EL
            MOV  DPTR, #MSG_ISS_S
            ACALL SEND_STRING
            ACALL PRINT_NL
            RET
SB_AV:      MOV  DPTR, #MSG_AVL_S
            ACALL SEND_STRING
            ACALL PRINT_NL
            RET
SB_EL:      ACALL PRINT_NL
            RET
SB_NF:      MOV  DPTR, #MSG_NOTFND
            ACALL SEND_STRING
            RET

;====================================================================
; ISSUE_BOOK
;====================================================================
ISSUE_BOOK:
            MOV  DPTR, #MSG_ENT_SID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_STUD_ID, A
            ACALL PRINT_NL
            
            ACALL FIND_STUDENT
            MOV  A, FOUND_FLAG
            JZ   IB_NO_STUD

            ; Check Fines (Due Restriction)
            INC  R1               ; R1 points to Fine
            MOV  A, @R1
            JZ   IB_CHK_LIM
            MOV  DPTR, #MSG_HASFINE
            ACALL SEND_STRING
            RET

IB_CHK_LIM: INC  R1               ; R1 points to Book Count
            MOV  A, @R1
            CJNE A, #06H, IB_GET_BK
            JC   IB_GET_BK        ; If Count < 6, proceed
            MOV  DPTR, #MSG_LIMIT
            ACALL SEND_STRING
            RET

IB_GET_BK:  MOV  DPTR, #MSG_ENT_ID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_ID, A       ; Save to TEMP_ID for FIND_BOOK
            MOV  TEMP_BOOK_ID, A
            ACALL PRINT_NL
            
            ACALL FIND_BOOK
            MOV  A, FOUND_FLAG
            JZ   IB_NO_BK
            
            ACALL GET_REC_ADDR
            INC  R0               ; R0 points to Book Status
            MOV  A, @R0
            JZ   IB_DO_ISSUE
            MOV  DPTR, #MSG_ALISS
            ACALL SEND_STRING
            RET

IB_DO_ISSUE:
            ; 1. Update Book DB
            MOV  @R0, #ISSUED_ST
            INC  R0
            MOV  A, @R0
            INC  A
            MOV  @R0, A           ; Inc issue count
            INC  FINE_CTR
            
            ; 2. Update Student DB
            MOV  A, @R1           ; R1 still points to Book Count
            INC  A
            MOV  @R1, A           ; Inc Student Book Count
            
            ; 3. Find empty slot in student array
            MOV  R3, #06H         ; 6 slots to check
IB_ARR_L:   INC  R1
            MOV  A, @R1
            JZ   IB_ARR_INS       ; Found empty slot (00H)
            DJNZ R3, IB_ARR_L
IB_ARR_INS: MOV  @R1, TEMP_BOOK_ID; Insert Book ID
            
            MOV  DPTR, #MSG_BKISS
            ACALL SEND_STRING
            RET

IB_NO_STUD: MOV  DPTR, #MSG_NO_STUD
            ACALL SEND_STRING
            RET
IB_NO_BK:   MOV  DPTR, #MSG_NOTFND
            ACALL SEND_STRING
            RET

;====================================================================
; RETURN_BOOK (Enhanced with Fine System)
;====================================================================
RETURN_BOOK:
            MOV  DPTR, #MSG_ENT_SID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_STUD_ID, A
            ACALL PRINT_NL
            
            ACALL FIND_STUDENT
            MOV  A, FOUND_FLAG
            JZ   IB_NO_STUD
            
            MOV  DPTR, #MSG_ENT_ID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_ID, A
            MOV  TEMP_BOOK_ID, A
            ACALL PRINT_NL

            ; Ask for Late Days
            MOV  DPTR, #MSG_LATE
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  DAYS_LATE, A
            ACALL PRINT_NL

            ; Update Fine if days > 0
            MOV  A, DAYS_LATE
            JZ   RB_PROC_RET
            MOV  B, #5            ; Fine is 5 per day
            MUL  AB
            ; R1 points to Student ID, R1+1 is Fine
            INC  R1               
            ADD  A, @R1           ; Add to existing fine
            MOV  @R1, A
            DEC  R1               ; Restore R1 to ID

RB_PROC_RET:
            ; 1. Update Book DB
            ACALL FIND_BOOK
            MOV  A, FOUND_FLAG
            JZ   IB_NO_BK
            ACALL GET_REC_ADDR
            INC  R0
            MOV  @R0, #AVAIL_ST
            
            ; 2. Update Student DB (Remove Book ID)
            MOV  A, R1
            ADD  A, #2
            MOV  R1, A            ; R1 points to Book Count
            MOV  A, @R1
            DEC  A
            MOV  @R1, A           ; Dec Student Book Count
            
            ; 3. Clear from array
            MOV  R3, #06H
RB_ARR_L:   INC  R1
            MOV  A, @R1
            CJNE A, TEMP_BOOK_ID, RB_ARR_N
            MOV  @R1, #00H        ; Clear the slot
            SJMP RB_DONE
RB_ARR_N:   DJNZ R3, RB_ARR_L

RB_DONE:    MOV  DPTR, #MSG_RETRN
            ACALL SEND_STRING
            RET

;====================================================================
; DELETE_BOOK : logical delete only (status -> FFH)
;====================================================================
DELETE_BOOK:
            MOV  DPTR, #MSG_ENT_ID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_ID, A
            ACALL PRINT_NL
            ACALL FIND_BOOK
            MOV  A, FOUND_FLAG
            JZ   DB_NF
            ACALL GET_REC_ADDR     ; R0 = record base
            INC  R0                ; R0 -> status
            MOV  @R0, #DELETED_ST  ; logical delete
            MOV  DPTR, #MSG_DELED
            ACALL SEND_STRING
            RET
DB_NF:      MOV  DPTR, #MSG_NOTFND
            ACALL SEND_STRING
            RET

;====================================================================
; SUMMARY : count and display available, issued, deleted slots
;====================================================================
SUMMARY:
            MOV  DPTR, #MSG_SUMHDR
            ACALL SEND_STRING
            MOV  R3, #00H
            MOV  R4, #00H
            MOV  R5, #00H
            MOV  R6, #00H
SM_L:       MOV  A, R6
            CJNE A, BOOK_CNT, SM_C
            SJMP SM_PR             ; all slots scanned
SM_C:       ACALL GET_REC_ADDR
            INC  R0                ; R0 -> status byte
            MOV  A, @R0
            JZ   SM_AV             ; AVAIL
            CJNE A, #ISSUED_ST, SM_CD
            INC  R4
            SJMP SM_N
SM_CD:      CJNE A, #DELETED_ST, SM_N
            INC  R5
            SJMP SM_N
SM_AV:      INC  R3
SM_N:       INC  R6
            SJMP SM_L
SM_PR:      MOV  DPTR, #MSG_TOT
            ACALL SEND_STRING
            MOV  A, BOOK_CNT
            ACALL PRINT_DEC
            ACALL PRINT_NL
            MOV  DPTR, #MSG_AVCNT
            ACALL SEND_STRING
            MOV  A, R3
            ACALL PRINT_DEC
            ACALL PRINT_NL
            MOV  DPTR, #MSG_ISCNT
            ACALL SEND_STRING
            MOV  A, R4
            ACALL PRINT_DEC
            ACALL PRINT_NL
            MOV  DPTR, #MSG_DKCNT
            ACALL SEND_STRING
            MOV  A, R5
            ACALL PRINT_DEC
            ACALL PRINT_NL
            MOV  DPTR, #MSG_BORCNT
            ACALL SEND_STRING
            MOV  A, FINE_CTR
            ACALL PRINT_DEC
            ACALL PRINT_NL
            RET
            
;====================================================================
; FIND_STUDENT : Searches for TEMP_STUD_ID
; Returns FOUND_FLAG=01H, R1=Student Base Addr, R6=Student Index
;====================================================================
FIND_STUDENT:
            MOV  FOUND_FLAG, #00H
            MOV  R1, #STUD_BASE
            MOV  R6, #00H
FST_L:      MOV  A, R6
            CJNE A, #MAX_STUDENTS, FST_C
            RET                   ; Not found
FST_C:      MOV  A, @R1           ; Get ID
            CJNE A, TEMP_STUD_ID, FST_N
            MOV  FOUND_FLAG, #01H ; Match found!
            RET
FST_N:      MOV  A, R1
            ADD  A, #STUD_REC_SIZE
            MOV  R1, A            ; Move to next record
            INC  R6
            SJMP FST_L

;====================================================================
; PRINT_STUDENT_NAME : Prints name based on index in R6
;====================================================================
PRINT_STUDENT_NAME:
            MOV  A, R6
            JZ   PSN_0
            DEC  A
            JZ   PSN_1
            DEC  A
            JZ   PSN_2
            MOV  DPTR, #NAME_3
            SJMP PSN_P
PSN_0:      MOV  DPTR, #NAME_0
            SJMP PSN_P
PSN_1:      MOV  DPTR, #NAME_1
            SJMP PSN_P
PSN_2:      MOV  DPTR, #NAME_2
PSN_P:      ACALL SEND_STRING
            RET
            
;====================================================================
; VIEW_STUDENT : Displays Details, Fines, and Book IDs
;====================================================================
VIEW_STUDENT:
            MOV  DPTR, #MSG_ENT_SID
            ACALL SEND_STRING
            ACALL READ_NUMBER
            MOV  TEMP_STUD_ID, A
            ACALL PRINT_NL
            
            ACALL FIND_STUDENT
            MOV  A, FOUND_FLAG
            JZ   VS_NO_STUD

            MOV  DPTR, #MSG_S_NAME
            ACALL SEND_STRING
            ACALL PRINT_STUDENT_NAME
            ACALL PRINT_NL
            
            ; Print Fine
            MOV  DPTR, #MSG_S_FINE
            ACALL SEND_STRING
            INC  R1
            MOV  A, @R1
            ACALL PRINT_DEC
            ACALL PRINT_NL
            
            ; Print Book Count
            MOV  DPTR, #MSG_S_CNT
            ACALL SEND_STRING
            INC  R1
            MOV  A, @R1
            MOV  R5, A            ; Save count for loop
            ACALL PRINT_DEC
            ACALL PRINT_NL
            
            ; Print Book IDs
            MOV  A, R5
            JZ   VS_DONE          ; No books issued
            MOV  DPTR, #MSG_S_BKS
            ACALL SEND_STRING
            MOV  R3, #06H
VS_B_L:     INC  R1
            MOV  A, @R1
            JZ   VS_B_N           ; Slot empty
            ACALL PRINT_DEC       ; Print Book ID
            MOV  A, #' '
            ACALL SEND_CHAR
VS_B_N:     DJNZ R3, VS_B_L
            ACALL PRINT_NL
VS_DONE:    RET
VS_NO_STUD: MOV  DPTR, #MSG_NO_STUD
            ACALL SEND_STRING
            RET

;====================================================================
; EXIT_PROG : print exit message and halt in safe infinite loop
;====================================================================
EXIT_PROG:
            MOV  DPTR, #MSG_BYE
            ACALL SEND_STRING
EP_H:       SJMP EP_H

;====================================================================
; String constants (code space, null-terminated with 00H)
;====================================================================
MSG_WELCOME:
    DB 0DH,0AH
    DB "================================",0DH,0AH
    DB "  Library Management System   ",0DH,0AH
    DB "================================",0DH,0AH
    DB 00H

MSG_MENU:
    DB 0DH,0AH,"----- MENU -----",0DH,0AH
    DB "1. Add Book",0DH,0AH
    DB "2. View Books",0DH,0AH
    DB "3. Search Book",0DH,0AH
    DB "4. Issue Book",0DH,0AH
    DB "5. Return Book",0DH,0AH
    DB "6. Delete Book",0DH,0AH
    DB "7. Summary",0DH,0AH
    DB "8. Exit",0DH,0AH
    DB "9. View Student",0DH,0AH
    DB "Choice: ",00H

MSG_ENT_ID:
    DB "Enter Book ID: ",00H

MSG_ADDED:
    DB 0DH,0AH,"Book Added Successfully.",0DH,0AH,00H

MSG_EXISTS:
    DB 0DH,0AH,"Book Already Exists.",0DH,0AH,00H

MSG_FULL:
    DB 0DH,0AH,"Storage Full.",0DH,0AH,00H

MSG_FOUND:
    DB 0DH,0AH,"Book Found.",00H

MSG_ATIDX:
    DB " Slot:",00H

MSG_NOTFND:
    DB 0DH,0AH,"Book Not Found.",0DH,0AH,00H

MSG_BKISS:
    DB 0DH,0AH,"Book Issued.",0DH,0AH,00H

MSG_ALISS:
    DB 0DH,0AH,"Not Available (Already Issued).",0DH,0AH,00H

MSG_RETRN:
    DB 0DH,0AH,"Book Returned.",0DH,0AH,00H

MSG_ALAV:
    DB 0DH,0AH,"Book Already Available.",0DH,0AH,00H

MSG_DELED:
    DB 0DH,0AH,"Book Deleted.",0DH,0AH,00H

MSG_INVALID:
    DB 0DH,0AH,"Invalid Option. Try again.",0DH,0AH,00H

MSG_BYE:
    DB 0DH,0AH,"Exiting. Goodbye!",0DH,0AH,00H

MSG_VH:
    DB 0DH,0AH,"--- Book Records ---",0DH,0AH,00H

MSG_EMPTY:
    DB "No records in database.",0DH,0AH,00H

MSG_SLOT:
    DB "[Slot:",00H

MSG_IDLBL:
    DB "] ID:",00H

MSG_STLBL:
    DB " St:",00H

MSG_ICLBL:
    DB " Iss:",00H

MSG_AVL_S:
    DB "AVAIL",00H

MSG_ISS_S:
    DB "ISSUED",00H

MSG_DEL_S:
    DB "DELETED",00H

MSG_UNK_S:
    DB "?????",00H

MSG_SUMHDR:
    DB 0DH,0AH,"--- Summary ---",0DH,0AH,00H

MSG_TOT:
    DB "Total Slots : ",00H

MSG_AVCNT:
    DB "Available   : ",00H

MSG_ISCNT:
    DB "Issued      : ",00H

MSG_DKCNT:
    DB "Deleted     : ",00H

MSG_BORCNT:
    DB "Total Issued: ",00H
        
MSG_ENT_SID: DB "Enter Student ID (1-4): ",00H
    
MSG_NO_STUD: DB 0DH,0AH,"Student Not Found.",0DH,0AH,00H
    
MSG_HASFINE: DB 0DH,0AH,"Due Restriction: Pay Fine First!",0DH,0AH,00H
    
MSG_LIMIT:   DB 0DH,0AH,"Limit Reached: Max 6 Books.",0DH,0AH,00H
    
MSG_LATE:    DB "Days Late (0-99): ",00H

MSG_S_NAME:  DB "Name: ",00H
    
MSG_S_FINE:  DB "Fine Due: Rs.",00H
    
MSG_S_CNT:   DB "Books Issued: ",00H
    
MSG_S_BKS:   DB "Book IDs: ",00H

; Hardcoded Student Names
NAME_0:      DB "Aleena",00H
NAME_1:      DB "Raj",00H
NAME_2:      DB "Sameeksha",00H
NAME_3:      DB "David",00H

            END