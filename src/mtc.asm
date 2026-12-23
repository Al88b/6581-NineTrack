; ---------------------------------------------------------------------------
; MIDI Time Code and MIDI clock for NineTrack, through a TeensyROM's emulated
; MIDI interface
;
;   SHIFT+M cycles  OFF -> MTC SYNC (follow time code) -> MTC SEND
;                       -> CLK SYNC (follow MIDI clock) -> CLK SEND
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
CIATBL    = $DC06
CIATBH    = $DC07
CIACRB    = $DC0F
UDTIM     = $FFEA
SCNKEY    = $FF9F

CLKGONE   = 30          ; the same for MIDI clock, which may be slow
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
        ldx #9                  ; PAL
inst1:  ldy #0
inst2:  lda latches,x
        sta nomlo,y
        inx
        iny
        cpy #9
        bne inst2
        cli
        rts

latches:                        ; 60 Hz as the KERNAL sets it, and half of that
        .word $4295, $214A      ; then a 48th of a beat per SPEED unit,
        .word 1420              ; and 10 beats per minute in 256-cycle units
        .byte $4F, $93, $24     ; 2397007 (NTSC)
        .word $4025, $2012
        .word 1368
        .byte $37, $3C, $23     ; 2309175 (PAL)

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
; A = 0 off, 1 MTC sync, 2 MTC send, 3 clock sync, 4 clock send
setmode:
        sei
        ldx mode
        beq setm1
        pha
        lda crun
        beq setm0
        cpx #4
        bne setm0
        lda #$FC                ; do not leave the slaves running
        jsr txbyte
        jsr txready             ; let it out before the reset below
setm0:  jsr tboff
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
        beq setm4
        lsr
        bcc setm3
        lda #$95                ; receive interrupt on
        jsr wrctrl
        jsr timebase
setm3:  lda #6
        sta sent
        lda speed
        sta mtk
        lda mode
        cmp #2
        bne setm4
        lda hlflo               ; 120 Hz: one quarter frame each, at 30 fps
        sta CIATLO
        lda hlfhi
        sta CIATHI
setm4:  cli
        rts

tboff:  lda #$02
        sta CIAICR
        lda #$08
        sta CIACRB
        rts

; CIA 2 timer B counts down once per 256 cycles, to time incoming clocks
timebase:
        lda #$FF
        ldx #0
        sta $DD04
        stx $DD05
        sta $DD06
        sta $DD07
        lda #$11
        sta $DD0E
        lda #$51
        sta $DD0F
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
        beq kf1b
        cmp #3
        bne kf1a
        lda crun                ; the master is playing: it is in charge
        jmp kf1c
kf1b:   lda lost
kf1c:   beq kf1a
        lda #0
        sta hold
        rts
kf1a:   lda #0
        sta hold
        jsr p_stop
        lda #0
        sta sending             ; begin a fresh run
        jmp $346E

kf3:    jsr drop
        jsr p_stop
        lda #0
        sta sending
        jmp $347A
kf5:    jsr drop
        jmp p_stop

; Let go of the master until it stops, or until F1
drop:   lda mode
        lsr
        bcc drop2
        sei
        ldx lost
        lsr
        bcc drop0
        ldx crun
drop0:  txa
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
        beq paus1
        sei
        lda #1
        sta susp
        lda mode
        cmp #4
        bne paus2
        jsr tboff               ; the KERNAL needs timer B for the drive
        lda #6
        sta sent
paus2:  lda mode
        lsr
        bcc paus3
        lda #0
        sta locked
        sta lost
        sta expect
        jsr nominal
paus3:  cli
paus1:  rts
resume: lda #0
        sta susp
        rts

kmtc:   jsr p_stop
        lda mode
        bne kmt1
        sei
        jsr detect
        cli
        lda #5                  ; nothing found
        bcs kmt3
        lda #0
kmt1:   clc
        adc #1
        cmp #5
        bne kmt2
        lda #0
kmt2:   pha
        jsr setmode
        pla
kmt3:   tay
        lda msgl,y
        ldx msgh,y
        jmp showmsg

msgl:   .byte <moff, <msync, <msend, <mcsyn, <mcsnd, <mnone
msgh:   .byte >moff, >msync, >msend, >mcsyn, >mcsnd, >mnone
moff:   .text "MIDI SYNC OFF"
msync:  .text "SONG FOLLOWS INCOMING TIME CODE"
msend:  .text "F1 PLAYS AND SENDS 30 FPS TIME CODE"
mcsyn:  .text "SONG FOLLOWS INCOMING MIDI CLOCK"
mcsnd:  .text "MIDI CLOCK MASTER, TEMPO FROM SPEED"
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
        cpx #3
        bcc sta7
        jmp stclk               ; flags: equal for mode 3
sta7:        cpx #2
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
        bne sta3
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
        cmp #8
        bcc sta8
        jmp stbpm
sta8:
        cmp #4
        bcc sta5
        cmp #6
        bcs sta5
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

stclk:  bne stc1
        ldx #7
        lda hold
        bne stc9
        dex                     ; 6: waiting
        lda lost
        beq stc9
        lda beat+1
        beq stc9
        ldx #8
        lda bpmnew
        beq stc9
        lda #0
        sta bpmnew
        sei
        lda beat
        sta bdv
        lda beat+1
        sta bdv+1
        cli
        ldy #2
stc2:   lda bpmk,y
        sta bn,y
        dey
        bpl stc2
        jsr bdiv
        ldx #8
        bne stc9
stc1:   lda speed               ; 900 / SPEED beats per minute
        cmp bspd
        beq stc3
        sta bspd
        sta bdv
        lda #0
        sta bdv+1
        sta bn+2
        lda #<9000
        sta bn
        lda #>9000
        sta bn+1
        jsr bdiv
stc3:   ldx #9
stc9:   jmp sta3

; four digits of bpm, the last one after the point
stbpm:  lda bpm
        sta bn
        lda bpm+1
        sta bn+1
        ldx #0
stb1:   ldy #$30
stb2:   lda bn
        sec
        sbc p10l,x
        pha
        lda bn+1
        sbc p10h,x
        bcc stb3
        sta bn+1
        pla
        sta bn
        iny
        bne stb2
stb3:   pla
        tya
        cpx #0
        bne stb4
        cmp #$30
        bne stb4
        lda #$20
stb4:   ldy bcol,x
        sta SCR,y
        inx
        cpx #4
        bne stb1
        rts
p10l:   .byte <1000, <100, 10, 1
p10h:   .byte >1000, >100, 0, 0
bcol:   .byte 9, 10, 11, 13

; bpm = bn (24 bit) / bdv (16 bit), rounded, for the main loop only
bdiv:   lda bdv+1               ; add half of it, to round
        lsr
        tay
        lda bdv
        ror
        clc
        adc bn
        sta bn
        tya
        adc bn+1
        sta bn+1
        bcc bdv0
        inc bn+2
bdv0:   lda #0
        sta brem
        sta brem+1
        ldx #24
bdv1:   asl bn
        rol bn+1
        rol bn+2
        rol brem
        rol brem+1
        lda brem
        sec
        sbc bdv
        tay
        lda brem+1
        sbc bdv+1
        bcc bdv2
        sta brem+1
        sty brem
        inc bn
bdv2:   dex
        bne bdv1
        lda bn
        sta bpm
        lda bn+1
        sta bpm+1
        rts

sttab:  .byte 0, 17, 34, 51, 68, 85, 102, 119, 136, 153
sttext: .scr "SHIFT+M: MIDI OFF"
        .scr "MTC SYNC WAITING "
        .scr "MTC SEND READY   "
        .scr "MTC SYNC ON HOLD "
        .scr "MTC SYNC @@:@@:@@"
        .scr "MTC SEND @@:@@:@@"
        .scr "CLK SYNC WAITING "
        .scr "CLK SYNC ON HOLD "
        .scr "CLK SYNC @@@.@   "
        .scr "CLK SEND @@@.@   "

; --- interrupt ------------------------------------------------------------------
irq:    lda mode
        bne irq1
        jmp p_irq
irq1:   lda CIAICR
        sta flags
        and #1
        sta pend                ; a 60 Hz (or 120 Hz) tick is due
        lda CIATHI
        sta thi
        jsr drain
        lda mode
        cmp #3
        bcc irq2
        bne irq3
        jmp icsyn
irq3:   jmp icsnd
irq2:   cmp #1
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

; --- MIDI clock output -----------------------------------------------------------
; Six clocks per step. The first one goes out with the step's sound, timer B
; spaces the other five. Without a song, steps are only counted.
icsnd:  lda pend
        bne ics1
        jsr tbtick
        jsr flush
        jmp KRET
ics1:   lda flags               ; timer B may have run out as well
        jsr tbtick
        lda startp              ; Start or Continue, one tick after the step
        beq ics2
        jsr txbyte
        lda #0
        sta startp
        lda #1
        sta crun
ics2:   lda playing
        bne ics4
        sta sending
        sta ev
        sta startp
        lda crun
        beq ics3
        lda #0
        sta crun
        lda #$FC
        jsr txbyte
ics3:   dec mtk
        bne ics8
        jsr event
        jmp ics8
ics4:   lda ev
        beq ics5
        dec ev
        bne ics5
        jsr event
ics5:   lda tickcnt
        cmp #1
        bne ics8
        lda #LEAD
        sta ev
        lda sending
        bne ics8
        jsr begin
ics8:   jsr flush
        jsr p_tick
        jsr UDTIM               ; as KIRQ, which would swallow timer B's flag
        jsr SCNKEY
        jmp KRET

begin:  inc sending
        lda #0
        sta owed
        lda #6                  ; no clocks before the first beat
        sta sent
        lda crun
        beq beg1
        lda #0
        sta crun
        lda #$FC
        jsr txbyte
beg1:   lda #$FA
        sta startp
        lda playing
        cmp #1
        bne beg2
        lda ordpos
        beq beg2
        lda #$FB
        sta startp
        jsr txready
        bcc beg2
        lda #$F2                ; song position in steps
        jsr wrdata
        lda ordpos
        and #3
        asl
        asl
        asl
        asl
        asl
        jsr wrdata
        lda ordpos
        lsr
        lsr
        jsr wrdata
beg2:   rts

; First clock of a step
event:  lda speed
        sta mtk
        lda susp
        bne evt1
        lda #7                  ; and any that went missing
        sec
        sbc sent
        clc
        adc owed
        sta owed
        lda #1
        sta sent
        lda #0
        sta half
        lda tbunit
        sta ma
        lda tbunit+1
        sta ma+1
        lda speed
        sta mb
        jsr mul
        lda n
        sta CIATBL
        lda n+1
        sta CIATBH
        lda #$11
        sta CIACRB
        lda CIAICR              ; it was about to run out: forget that
        lda #$82
        sta CIAICR
evt1:   rts

tbtick: lda flags
        and #2
        beq evt1
        lda half
        eor #1
        sta half
        bne evt1
        lda sent
        cmp #6
        bcs evt1
        inc sent
        inc owed
        rts

flush:  lda owed
        beq evt1
        cmp #13                 ; stuck: do not pile up
        bcc flu1
        lda #12
        sta owed
flu1:   lda #$F8
        jsr txbyte
        bcc evt1
        dec owed
        jmp flush

; Send a one-byte message. Carry clear if the interface stays busy
txbyte: pha
        jsr txready
        pla
        bcc evt1
        jmp wrdata
txready:
        ldx #40
txr1:   jsr rdstat
        and #$02
        bne txr2
        dex
        bne txr1
        clc
        rts
txr2:   sec
        rts

; --- following MIDI clock ----------------------------------------------------------
; The player keeps its ticks, "cspd" of them per step, but their rate follows
; the master: a tick lasts beat/4/cspd, corrected by the distance to the clock.
icsyn:  lda pend
        bne icy1
        jmp KRET
icy1:   lda #$95                ; see nmi
        jsr wrctrl
        lda lost
        beq icy2
        dec lost
        bne icy2
        lda #0
        sta hist
        sta crun
        sta hold
        jsr unlock
icy2:   jsr ctick
        jmp KIRQ

; One player tick, with our own number of ticks per step
ctick:  lda locked
        beq ctk2
        inc pos
        bne ctk1
        inc pos+1
        bne ctk1
        inc pos+2
ctk1:   lda tickcnt
        cmp #1
        bne ctk2
        jsr p_tick
        lda cspd
        sta tickcnt
        rts
ctk2:   jmp p_tick

unlock: lda locked
        beq unl1
        lda #0
        sta locked
        jsr nominal
        jsr p_stop
        inc dirty
unl1:   rts

realtm: ldx mode
        cpx #3
        bne unl1
        cmp #$F8
        beq clock
        cmp #$FA
        beq rtstart
        cmp #$FB
        beq rtcont
        cmp #$FC
        bne unl1
        lda #0
        sta crun
        sta hold
        jmp unlock
rtstart:
        jsr unlock
        lda #0
        sta cstep
        sta cstep+1
        sta c6
rtcont: lda #1
        sta crun
        sta skew
        lda #CLKGONE            ; give the first clock time to come
        sta lost
        lda #0
        sta hold
        rts

songpos:                        ; A = high 7 bits, qdata = low 7 bits
        ldx mode
        cpx #3
        bne unl1
        lsr
        sta cstep+1
        lda #0
        ror
        ora qdata
        sta cstep
        lda #0
        sta c6
        jmp unlock

clock:  lda #CLKGONE
        sta lost
        jsr tempo
        lda crun
        beq unl1
        lda c6
        bne clk1
        lda locked
        bne clk1
        lda hold
        ora susp
        bne clk2
        jsr join
        jmp clk2
clk1:   lda locked
        beq clk2
        jsr track
clk2:   inc c6
        lda c6
        cmp #6
        bcc clk3
        lda #0
        sta c6
        inc cstep
        bne clk3
        inc cstep+1
clk3:   rts

; Length of the last 24 clocks, in "beat", in units of 256 cycles
tempo:  lda $DD07
        ldx $DD06
        cmp $DD07
        bne tempo
        tay                     ; it counts down
        txa
        eor #$FF
        tax
        tya
        eor #$FF
        tay                     ; now X/Y
        lda hist
        bne tmp1
        stx last
        sty last+1
        sta ringi
        jmp tmp4
tmp1:   lda skew                ; clocks may restart out of step with Start:
        bne tmp3                ; take the interval before as this one
        txa
        sec
        sbc last
        sta gap
        tya
        sbc last+1
        sta gap+1
tmp3:   stx last
        sty last+1
        lda vt
        clc
        adc gap
        sta vt
        lda vt+1
        adc gap+1
        sta vt+1
tmp4:   lda #0
        sta skew
        ldy #0                  ; how often to double
        ldx ringi
        lda hist
        cmp #24
        beq tmp5
        ldx #0
        iny
        cmp #12
        beq tmp5
        iny
        cmp #6
        bne tmp7
tmp5:   lda vt
        sec
        sbc ringl,x
        sta beat
        lda vt+1
        sbc ringh,x
        sta beat+1
tmp6:   dey
        bmi tmp8
        asl beat
        rol beat+1
        jmp tmp6
tmp8:   lda hist                ; show it once per beat
        cmp #24
        bne tmp0
        lda ringi
        bne tmp7
tmp0:        inc bpmnew
tmp7:   ldx ringi
        lda vt
        sta ringl,x
        lda vt+1
        sta ringh,x
        inx
        cpx #24
        bcc tmp9
        ldx #0
tmp9:   stx ringi
        lda hist
        cmp #24
        bcs tmpa
        inc hist
tmpa:   rts

; Start the player on step "cstep", at once
join:   jsr p_stop
        lda speed               ; no tempo known yet: the song's own
        ldx beat+1
        beq joi4
        lda beat                ; ticks per step that keep them near 60 Hz
        clc
        adc #128
        txa
        adc #0
        cmp #3
        bcs joi1
        lda #3
joi1:   cmp #64
        bcc joi2
        lda #63
joi2:   sta cspd                ; the song's own SPEED if it is close
        sec
        sbc speed
        clc
        adc #1
        cmp #3
        bcs joi5
        lda speed
joi4:   sta cspd
joi5:   jsr period
        lda cstep
        sta n
        and #31
        sta curstep
        lda cstep+1
        sta n+1
        lda #0
        sta n+2
        sta pos
        sta pos+1
        sta pos+2
        sta rclk
        sta rclk+1
        sta bad
        sta pend
        ldx #5
joi3:   lsr n+1
        ror n
        dex
        bne joi3
        lda songlen
        jsr div
        sta ordpos
        tax
        lda order,x
        sta curpat
        lda #1
        sta tickcnt
        sta playing
        sta locked
        sta dirty
        lda blat
        sta CIATLO
        lda blat+1
        sta CIATHI
        lda CIACRA
        ora #$10
        sta CIACRA
        lda CIAICR
        jsr ctick               ; the step and both ticks until its sound: all
        jsr ctick               ; voices are silent, so there is no need to wait
        jmp ctick

; blat = length of a tick = beat * 256 / 4 / cspd cycles
period: lda beat+1
        bne per1
        lda nomlo
        sta blat
        lda nomhi
        sta blat+1
        rts
per1:   sta n+1
        lda beat
        sta n
        lda #0
        sta n+2
        ldx #6
per2:   asl n
        rol n+1
        rol n+2
        dex
        bne per2
        lda cspd
        jsr div
        lda n
        sta blat
        lda n+1
        sta blat+1
        rts

; Another clock while playing: compare it with the player
track:  inc rclk
        bne trk1
        inc rclk+1
trk1:   lda rclk+1              ; every 64 steps, count from 0 again
        beq trk3
        lda rclk
        cmp #<384
        bne trk3
        lda #0
        sta rclk
        sta rclk+1
        sta n
        lda cspd
        lsr
        ror n
        lsr
        ror n
        sta n+1
        lda pos
        sec
        sbc n
        sta pos
        lda pos+1
        sbc n+1
        sta pos+1
        lda pos+2
        sbc #0
        sta pos+2
trk3:   lda c6
        bne trk4
        jsr period
        lda blat+1              ; tempo has moved too far for these ticks
        cmp #36
        bcc trk2
        cmp #105
        bcc trk4
trk2:   jmp trk5
trk4:   lda thi                 ; time left to the next tick, 1/256 ticks
        sta n+1
        lda #0
        sta n
        sta n+2
        lda blat+1
        jsr div
        lda n
        sta t
        lda n+1
        sta t+1
        lda rclk
        sta ma
        lda rclk+1
        sta ma+1
        lda cspd
        sta mb
        jsr mul
        lda n+1
        sta n+2
        lda n
        sta n+1
        lda #0
        sta n
        lda #6
        jsr div
        lda n
        clc
        adc t
        sta n
        lda n+1
        adc t+1
        sta n+1
        bcc trk6
        inc n+2
trk6:   lda n+1
        clc
        adc #LEAD
        sta n+1
        bcc trk7
        inc n+2
trk7:   lda pend
        eor #1
        lsr
        lda n+1
        sbc pos
        sta n+1
        lda n+2
        sbc pos+1
        sta n+2
        lda n+1                 ; within three ticks?
        clc
        adc #3
        tax
        lda n+2
        adc #0
        bne trk8
        cpx #6
        bcs trk8
        sta bad
        asl n
        rol n+1
        asl n
        rol n+1
        lda blat
        sec
        sbc n
        sta CIATLO
        lda blat+1
        sbc n+1
        sta CIATHI
        rts
trk8:   inc bad
        lda bad
        cmp #2
        bcc trk9
trk5:   lda #0                  ; join again on the next step
        sta locked
trk9:   rts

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
        bcs par4
        cmp #$80
        bcs par1
        ldx inqf
        beq par3
        dex
        beq par5
        dex
        beq par6
        ldx #0                  ; second byte of a song position
        stx inqf
        jmp songpos
par4:   jmp realtm
par5:   stx inqf
        jmp qframe
par6:   sta qdata
        ldx #3
        bne par2
par1:   ldx #0
        cmp #$F1
        beq par7
        cmp #$F2
        bne par2
        inx
par7:   inx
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
tbunit: .word 0
bpmk:   .byte 0, 0, 0
bpm:    .word 0
bn:     .byte 0, 0, 0
bdv:    .word 0
brem:   .word 0
flags:  .byte 0
blat:   .word 0                 ; cycles per tick at the master's tempo
last:   .word 0                 ; when the last clock came
gap:    .word 0                 ; and how long after the one before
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
inqf:   .byte 0                 ; 1 after F1, 2 after F2, 3 after its first byte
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
bspd:   .byte 0                 ; SPEED that "bpm" was worked out for
bpmnew: .byte 0
crun:   .byte 0                 ; the clock master is playing
; clock send
sent:   .byte 0                 ; clocks in this step
owed:   .byte 0                 ; clocks due but not yet out
half:   .byte 0
mtk:    .byte 0                 ; ticks to the next step while stopped
ev:     .byte 0                 ; ticks from a step to its first clock
startp: .byte 0                 ; Start or Continue still to send
; clock sync
cstep:  .word 0                 ; step the master is on
c6:     .byte 0                 ; clocks into it
cspd:   .byte 0                 ; ticks per step
rclk:   .word 0                 ; clocks since pos was 0
beat:   .word 0
hist:   .byte 0                 ; clocks timed so far, up to 24
ringi:  .byte 0
skew:   .byte 0
vt:     .word 0
zend:
ringl:  .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
ringh:  .byte 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
