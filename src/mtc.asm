; ---------------------------------------------------------------------------
; MIDI Time Code for NineTrack, through a TeensyROM's emulated MIDI interface
;
;   SHIFT+M cycles  OFF -> SYNC (follow incoming MTC) -> SEND (output MTC)
;
; Assembled by tools/build.py, which lays it over the original program. The
; playroutine at $0813-$0BFF is not touched, so saved songs are unaffected.
; ---------------------------------------------------------------------------

; --- the original program --------------------------------------------------
p_irqon   = $0857       ; save $0314, point it at the player
p_irqoff  = $0870       ; put $0314 back
p_irq     = $087F       ; player tick, then the KERNAL's IRQ
p_stop    = $0891       ; stop and silence the SID
p_tick    = $08DF       ; one player tick (60 Hz on PAL and NTSC)
playing   = $0B9D       ; 0 stopped, 1 song, 2 pattern
tickcnt   = $0BA3       ; ticks until the next step
ordpos    = $0BA4
curpat    = $0BA5
curstep   = $0BA6
speed     = $0E05       ; ticks per step
songlen   = $0E06       ; entries in the order list
order     = $0E46
showmsg   = $3CBB       ; message line, A/X = text
redraw    = $3DDE

GETIN     = $FFE4
KIRQ      = $EA31       ; KERNAL IRQ: clock, keyboard, acknowledge, return
KRET      = $EA81       ; KERNAL IRQ: only restore registers and return
CIATLO    = $DC04
CIATHI    = $DC05
CIAICR    = $DC0D
CIACRA    = $DC0E

TIMEOUT   = 8           ; ticks without a quarter frame that mean "stopped"
LEAD      = 2           ; ticks from a step to its sound (hard restart)

; --- hooks into the original program -----------------------------------------
* = $3336
        jsr install
* = $3370
        jsr idle
* = $337D
        lda #<keys
        ldx #>keys
* = $34A6
        jsr uninstall

* = $4360
; --- set up and tear down ---------------------------------------------------
install:
        jsr p_irqon
        sei
        lda $0318
        sta oldnmi
        lda $0319
        sta oldnmi+1
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319
        lda #<irq
        sta $0314
        lda #>irq
        sta $0315
        ldx #0                  ; NTSC
        lda $02A6
        beq inst1
        ldx #4                  ; PAL
inst1:  ldy #0
inst2:  lda latches,x
        sta nomlo,y
        inx
        iny
        cpy #4
        bne inst2
        cli
        rts

latches:                        ; 60 Hz as the KERNAL sets it, and half of that
        .word $4295, $214A
        .word $4025, $2012

uninstall:
        lda #0
        jsr setmode
        sei
        lda oldnmi
        sta $0318
        lda oldnmi+1
        sta $0319
        jsr p_stop
        jmp p_irqoff

; RESTORE may be about to drop to BASIC, where nothing would answer the MIDI
; interrupt. Silence it; the next tick turns it on again if we are still here.
nmi:    pha
        lda mode
        beq nmi1
        jsr aciaoff
nmi1:   pla
        jmp (oldnmi)

; --- MIDI interface (6850); the low bytes are filled in by detect -----------
rdstat: lda $DE00
        rts
rddata: lda $DE00
        rts
wrctrl: sta $DE00
        rts
wrdata: sta $DE00
        rts
aciaoff:
        lda #$03                ; master reset, also releases /IRQ
        jsr wrctrl
        lda #$15                ; 8N1, no interrupts
        jmp wrctrl

; Find which interface the TeensyROM emulates. Carry set if none.
detect: ldx #2
det1:   lda dstat,x
        sta rdstat+1
        lda drx,x
        sta rddata+1
        lda dctrl,x
        sta wrctrl+1
        lda dtx,x
        sta wrdata+1
        ldy #8                  ; an empty port reads noise, so ask repeatedly
det2:   lda #$03
        jsr wrctrl
        jsr rdstat
        and #$02
        bne det3
        lda #$15
        jsr wrctrl
        jsr rdstat
        and #$02
        beq det3
        dey
        bne det2
        clc
        rts
det3:   dex
        bpl det1
        sec
        rts
;             Sequential/Namesoft, Datel/Siel, Passport/Sentech
dctrl:  .byte $00, $04, $08
dtx:    .byte $01, $05, $09
dstat:  .byte $02, $06, $08
drx:    .byte $03, $07, $09

; --- modes --------------------------------------------------------------------
; A = 0 off, 1 sync, 2 send
setmode:
        sei
        ldx mode
        beq setm1
        pha
        jsr aciaoff
        pla
setm1:  sta mode
        ldx #zend-zstart-1
        lda #0
setm2:  sta zstart,x
        dex
        bpl setm2
        jsr nominal
        lda mode
        cmp #1
        bne setm3
        lda #$95                ; receive interrupt on
        jsr wrctrl
setm3:  lda mode
        cmp #2
        bne setm4
        lda hlflo               ; 120 Hz: one quarter frame each, at 30 fps
        sta CIATLO
        lda hlfhi
        sta CIATHI
setm4:  cli
        rts

nominal:
        lda nomlo
        sta CIATLO
        lda nomhi
        sta CIATHI
        rts

; --- keys ---------------------------------------------------------------------
keys:   .byte $85, <kf1, >kf1           ; F1 song
        .byte $86, <kf3, >kf3           ; F3 pattern
        .byte $87, <kf5, >kf5           ; F5 stop
        .byte $88, $86, $34             ; F7 panel
        .byte $89, <kf2, >kf2           ; F2 save
        .byte $8A, <kf4, >kf4           ; F4 load
        .byte $8B, <kf6, >kf6           ; F6 new
        .byte $8C, <kf8, >kf8           ; F8 directory
        .byte $40, $08, $35             ; @
        .byte $2A, $11, $35             ; *
        .byte $D1, $9A, $34             ; SHIFT+Q quit
        .byte $CD, <kmtc, >kmtc         ; SHIFT+M time code
        .byte 0

kf1:    lda mode
        cmp #1
        bne kf1a
        lda #0
        sta hold
        lda lost                ; time code running: it is in charge
        beq kf1a
        rts
kf1a:   jsr p_stop
        lda #0
        sta sending             ; begin a fresh run of time code
        jmp $346E

kf3:    jsr drop
        jmp $347A
kf5:    jsr drop
        jmp p_stop

; Let go of running time code until it stops, or until F1
drop:   lda mode
        cmp #1
        bne drop2
        sei
        lda lost
        beq drop1
        lda #1
        sta hold
drop1:  lda #0
        sta locked
        jsr nominal
        cli
drop2:  rts

; Disk access and NEW rewrite the song, so nothing may start it meanwhile
kf2:    jsr pause
        jsr $3816
        jmp resume
kf4:    jsr pause
        jsr $3923
        jmp resume
kf6:    jsr pause
        jsr $37A5
        jmp resume
kf8:    jsr pause
        jsr $3AD1
        jmp resume
pause:  lda mode
        cmp #1
        bne paus1
        sei
        lda #1
        sta susp
        lda #0
        sta locked
        sta lost
        sta expect
        jsr nominal
        cli
paus1:  rts
resume: lda #0
        sta susp
        rts

kmtc:   jsr p_stop
        lda mode
        beq kmt1
        cmp #1
        beq kmt2
        lda #0
        jsr setmode
        lda #<moff
        ldx #>moff
        jmp showmsg
kmt1:   sei
        jsr detect
        cli
        bcs kmt3
        lda #1
        jsr setmode
        lda #<msync
        ldx #>msync
        jmp showmsg
kmt2:   lda #2
        jsr setmode
        lda #<msend
        ldx #>msend
        jmp showmsg
kmt3:   lda #<mnone
        ldx #>mnone
        jmp showmsg

moff:   .text "TIME CODE OFF"
msync:  .text "SONG FOLLOWS INCOMING TIME CODE"
msend:  .text "F1 PLAYS AND SENDS 30 FPS TIME CODE"
mnone:  .text "NO MIDI. SET TEENSYROM SPECIAL IO"

; --- main loop, once per pass -----------------------------------------------
idle:   lda dirty
        beq idl1
        lda #0
        sta dirty
        jsr redraw
idl1:   jsr status
        jmp GETIN

SCR     = $040C                 ; top row, between the name and STOPPED/SONG
status: ldx mode
        beq sta3                ; X = 0: off
        cpx #2
        beq sta1
        ldx #3                  ; hold
        lda hold
        bne sta3
        ldx #1                  ; waiting
        lda lost
        beq sta3
        ldx #4                  ; following
        bne sta3
sta1:   lda sending
        beq sta3                ; X = 2: ready
        ldx #5                  ; sending
sta3:   ldy sttab,x
        stx stmp
        ldx #0
sta4:   lda sttext,y
        beq sta6                ; @: a digit goes here, do not blank it
        sta SCR,x
sta6:        iny
        inx
        cpx #17
        bne sta4
        lda stmp
        cmp #4
        bcc sta5
        lda tcm
        ldx #9
        jsr dec2
        lda tcs
        ldx #12
        jsr dec2
        lda tcf
        ldx #15
dec2:   ldy #$30
dec2a:  cmp #10
        bcc dec2b
        sbc #10
        iny
        bne dec2a
dec2b:  ora #$30
        sta SCR+1,x
        tya
        sta SCR,x
sta5:   rts

sttab:  .byte 0, 17, 34, 51, 68, 85
sttext: .scr "SHIFT+M: MTC OFF "
        .scr "MTC SYNC WAITING "
        .scr "MTC SEND READY   "
        .scr "MTC SYNC ON HOLD "
        .scr "MTC SYNC @@:@@:@@"
        .scr "MTC SEND @@:@@:@@"

; --- interrupt ------------------------------------------------------------------
irq:    lda mode
        bne irq1
        jmp p_irq
irq1:   lda CIAICR
        and #1
        sta pend                ; a 60 Hz (or 120 Hz) tick is due
        lda CIATHI
        sta thi
        jsr drain
        lda mode
        cmp #1
        bne isend

        lda pend
        bne isyn1
        jmp KRET
isyn1:  lda #$95                ; see nmi
        jsr wrctrl
        lda lost
        beq isyn2
        dec lost
        bne isyn2
        lda #0                  ; the time code has stopped
        sta hold
        sta expect
        lda locked
        beq isyn2
        lda #0
        sta locked
        jsr nominal
        jsr p_stop
        inc dirty
isyn2:  inc pos
        bne isyn3
        inc pos+1
        bne isyn3
        inc pos+2
isyn3:  jsr p_tick
        jmp KIRQ

isend:  lda pend
        beq isnd5
        lda playing
        cmp #1
        bne isnd2
        lda sending
        bne isnd1
        lda phase               ; begin together with a player tick
        bne isnd3
        jsr tcinit
        inc sending
isnd1:  jsr sendqf
        jmp isnd3
isnd2:  lda #0
        sta sending
isnd3:  lda phase               ; the player runs on every second interrupt
        eor #1
        sta phase
        beq isnd5
        jsr p_tick
        jmp KIRQ
isnd5:  jmp KRET

; --- output ---------------------------------------------------------------------
; Time of the order position about to play. A tick is half a frame at 30 fps.
tcinit: lda ordpos
        sta ma
        lda #0
        sta ma+1
        sta tch
        sta piece
        lda speed
        sta mb
        jsr mul
        ldx #4                  ; 32 steps / 2
tci1:   asl n
        rol n+1
        rol n+2
        dex
        bne tci1
        lda #30
        jsr div
        sta tcf
        lda #60
        jsr div
        sta tcs
        lda #60
        jsr div
        sta tcm
        lda #LEAD*2             ; line the time up with the first audible note
        sta delay
        rts

sendqf: lda delay
        beq sqf1
        dec delay
        rts
sqf1:   lda piece
        tax
        lsr
        tay
        lda tcf,y               ; frames, seconds, minutes, hours
        bcc sqf2
        lsr
        lsr
        lsr
        lsr
sqf2:   and #$0F
        ora qfhead,x
        pha
        jsr rdstat
        and #$02
        beq sqf3                ; still busy: skip this one, keep the time
        lda #$F1
        jsr wrdata
        pla
        jsr wrdata
        jmp sqf4
sqf3:   pla
sqf4:   inc piece
        lda piece
        cmp #8
        bcc sqf5
        lda #0
        sta piece
        lda tcf                 ; eight quarter frames are two frames
        clc
        adc #2
        sta tcf
        cmp #30
        bcc sqf5
        sbc #30
        sta tcf
        inc tcs
        lda tcs
        cmp #60
        bcc sqf5
        lda #0
        sta tcs
        inc tcm
        lda tcm
        cmp #60
        bcc sqf5
        lda #0
        sta tcm
        inc tch
        lda tch
        cmp #24
        bcc sqf5
        lda #0
        sta tch
sqf5:   rts
qfhead: .byte $00, $10, $20, $30, $40, $50, $60, $76     ; $06 = 30 fps

; --- input ------------------------------------------------------------------------
drain:  lda #24
        sta dcnt
drn1:   jsr rdstat
        and #$01
        beq drn2
        jsr rddata
        jsr parse
        dec dcnt
        bne drn1
drn2:   rts

parse:  cmp #$F8                ; clock and friends may appear anywhere
        bcs par3
        cmp #$80
        bcs par1
        ldx inqf
        beq par3
        ldx #0
        stx inqf
        jmp qframe
par1:   ldx #0
        cmp #$F1
        bne par2
        inx
par2:   stx inqf
par3:   rts

qframe: sta qdata
        lda mode
        cmp #1
        bne par3
        lda susp
        bne par3
        lda #TIMEOUT
        sta lost
        lda qdata
        lsr
        lsr
        lsr
        lsr
        tax                     ; which piece
        beq qfr1
        cpx expect
        beq qfr1
        lda #0                  ; out of order: wait for the next piece 0
        sta expect
        rts
qfr1:   lda qdata
        and #$0F
        sta nib,x
        inx
        stx expect
        cpx #8
        beq qfull
        rts

; All eight pieces are in. They name the frame that piece 0 arrived on, which
; is 1 3/4 frames ago.
qfull:  lda #0
        sta expect
        ldx #4
qfu1:   lda nib+1,x
        asl
        asl
        asl
        asl
        ora nib,x
        sta qdata
        txa
        lsr
        tay
        lda qdata
        and qmask,y
        cmp qlimit,y
        bcs par3                ; not a time
        sta tmpf,y
        dex
        dex
        bpl qfu1
        lda tmpf
        sta tcf
        lda tmps
        sta tcs
        lda tmpm
        sta tcm
        lda nib+7
        lsr
        and #3
        sta rate
        lda hold
        beq target
qfu2:   rts
qmask:  .byte $1F, $3F, $3F
qlimit: .byte 30, 60, 60

; Song time in ticks, t+1..t+3, and 1/256 ticks, t. Hours are left out, so a
; song starts on any full hour.
target: lda tcm
        sta mb
        lda #60
        sta ma
        lda #0
        sta ma+1
        sta t
        jsr mul
        lda n                   ; seconds
        clc
        adc tcs
        sta ma
        lda n+1
        adc #0
        sta ma+1
        lda rate
        cmp #2
        beq dropf
        lda #60
        sta mb
        jsr mul
        ldx #2
tgt1:   lda n,x
        sta t+1,x
        dex
        bpl tgt1
        ldx rate
        lda ratelo,x            ; 1/1024 ticks per frame
        sta ma
        lda ratehi,x
        sta ma+1
        lda tcf
        sta mb
        jsr mul
        ldx #2
tgt2:   lsr n+2
        ror n+1
        ror n
        dex
        bne tgt2
        jmp tgtadd

; 29.97 drop-frame: count real frames, each 2.002 ticks
dropf:  lda #30
        sta mb
        jsr mul
        lda tcm                 ; minutes not divisible by ten skip two
        ldx #0
drp1:   cmp #10
        bcc drp2
        sbc #10
        inx
        bne drp1
drp2:   stx qdata
        lda tcm
        sec
        sbc qdata
        asl
        sta qdata
        lda n
        clc
        adc tcf
        sta n
        bcc drp3
        inc n+1
        bne drp3
        inc n+2
drp3:   lda n
        sec
        sbc qdata
        sta n
        bcs drp4
        lda n+1
        bne drp5
        dec n+2
drp5:   dec n+1
drp4:   lda n
        asl
        sta t+1
        lda n+1
        rol
        sta t+2
        lda n+2
        rol
        sta t+3
        ldx #6                  ; .002 ticks are 64/125 of 1/256
drp6:   asl n
        rol n+1
        rol n+2
        dex
        bne drp6
        lda #125
        jsr div

tgtadd: ldx rate                ; the 1 3/4 frames, and LEAD
        lda n
        clc
        adc lagl,x
        sta n
        lda n+1
        adc lagh,x
        sta n+1
        lda n
        sta t
        lda t+1
        clc
        adc n+1
        sta t+1
        bcc tgta
        inc t+2
        bne tgta
        inc t+3
tgta:
; --- compare with where the player is
        lda locked
        beq tgtb
        lda speed               ; both change what a time means
        cmp oldspd
        bne tgtb
        lda songlen
        cmp oldlen
        beq follow
tgtb:   jmp locate
follow: lda thi                 ; time left to the next tick, 1/256 ticks
        ldx #0
        stx qdata
        asl
        rol qdata
        asl
        rol qdata
        ora #2
        clc
        adc t
        sta n
        lda t+1
        adc qdata
        sta n+1
        lda t+2
        adc #0
        sta n+2
        lda t+3
        adc #0
        sta n+3
        lda pend                ; carry = no tick due, borrow one if there is
        eor #1
        lsr
        lda n+1
        sbc pos
        sta n+1
        lda n+2
        sbc pos+1
        sta n+2
        lda n+3
        sbc pos+2
        sta n+3
        lda n+1                 ; within three ticks?
        clc
        adc #3
        tax
        lda n+2
        adc #0
        sta qdata
        lda n+3
        adc #0
        ora qdata
        bne away
        cpx #6
        bcs away
        lda #0
        sta bad
        asl n                   ; yes: run the ticks a little faster or slower
        rol n+1
        lda nomlo
        sec
        sbc n
        sta CIATLO
        lda nomhi
        sbc n+1
        sta CIATHI
        rts
away:   inc bad
        lda bad
        cmp #2
        bcs locate
        rts

; Move the song to time t and start it there
locate: lda #0                  ; next tick exactly on the next whole number:
        sec                     ; 256-t in 1/256 ticks, of 64 cycles each
        sbc t
        tay
        lsr
        lsr
        tax
        tya
        bne loc1
        ldx #$40
loc1:   lsr
        ror
        ror
        and #$C0
        sta CIATLO
        stx CIATHI
        lda CIACRA
        ora #$10
        sta CIACRA
        lda CIAICR
        jsr nominal
        lda t+1
        clc
        adc #1
        sta pos
        sta n
        lda t+2
        adc #0
        sta pos+1
        sta n+1
        lda t+3
        adc #0
        sta pos+2
        sta n+2
        jsr p_stop
        lda songlen
        sta oldlen
        lda speed
        sta oldspd
        jsr div                 ; steps, and ticks into the step
        ldx #1
        cmp #0
        beq loc4
        sta qdata
        lda speed
        sec
        sbc qdata
        tax
        inx
        inc n
        bne loc4
        inc n+1
        bne loc4
        inc n+2
loc4:   stx tickcnt
        lda n
        and #31
        sta curstep
        ldx #5
loc5:   lsr n+2
        ror n+1
        ror n
        dex
        bne loc5
        lda songlen
        jsr div                 ; the song repeats
        sta ordpos
        tax
        lda order,x
        sta curpat
        lda #1
        sta playing
        sta locked
        sta dirty
        lda #0
        sta pend
        sta bad
        rts

;             24    25    29.97 30 fps
ratelo: .byte <2560, <2458, 0, <2048
ratehi: .byte >2560, >2458, 0, >2048
lagl:   .byte <1120+LEAD*256, <1075+LEAD*256, <897+LEAD*256, <896+LEAD*256
lagh:   .byte >1120+LEAD*256, >1075+LEAD*256, >897+LEAD*256, >896+LEAD*256

; --- arithmetic -------------------------------------------------------------------
; n (24 bit) = ma (16 bit) * mb
mul:    lda #0
        sta n
        sta n+1
        sta n+2
        ldx #8
mul1:   asl n
        rol n+1
        rol n+2
        asl mb
        bcc mul2
        lda n
        clc
        adc ma
        sta n
        lda n+1
        adc ma+1
        sta n+1
        bcc mul2
        inc n+2
mul2:   dex
        bne mul1
        rts

; n (24 bit) = n / A, remainder in A; A up to 128
div:    sta dv
        lda #0
        ldx #24
div1:   asl n
        rol n+1
        rol n+2
        rol
        cmp dv
        bcc div2
        sbc dv
        inc n
div2:   dex
        bne div1
        rts

; --- variables -----------------------------------------------------------------------
mode:   .byte 0
oldnmi: .word 0
nomlo:  .byte 0
nomhi:  .byte 0
hlflo:  .byte 0
hlfhi:  .byte 0
pend:   .byte 0
thi:    .byte 0
stmp:   .byte 0
dcnt:   .byte 0
qdata:  .byte 0
rate:   .byte 0
oldspd: .byte 0
oldlen: .byte 0
ma:     .word 0
mb:     .byte 0
dv:     .byte 0
n:      .byte 0, 0, 0, 0
t:      .byte 0, 0, 0, 0
tmpf:   .byte 0
tmps:   .byte 0
tmpm:   .byte 0
zstart:                         ; cleared by setmode
tcf:    .byte 0                 ; the time received or sent
tcs:    .byte 0
tcm:    .byte 0
tch:    .byte 0
nib:    .byte 0, 0, 0, 0, 0, 0, 0, 0
pos:    .byte 0, 0, 0           ; the next tick, counted from the song's start
inqf:   .byte 0                 ; an F1 came, its data byte comes next
expect: .byte 0                 ; next piece in sequence
lost:   .byte 0                 ; counts down while no quarter frames come
locked: .byte 0
hold:   .byte 0
susp:   .byte 0
bad:    .byte 0
sending: .byte 0
phase:  .byte 0
piece:  .byte 0
delay:  .byte 0
dirty:  .byte 0
zend:
