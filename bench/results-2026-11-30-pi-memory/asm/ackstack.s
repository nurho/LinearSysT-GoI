	.arch armv8-a
	.file	"ackstack.c"
	.text
	.align	2
	.p2align 4,,11
	.type	touch_stack, %function
touch_stack:
.LFB16:
	.cfi_startproc
	mov	x1, -67108864
	mov	x12, 67108864
	mov	x0, 67108864
	sub	sp, sp, x12
	.cfi_def_cfa_offset 67108864
	add	x0, x0, x1
	mov	x2, 67108864
	add	x1, sp, x0
	.p2align 3,,7
.L2:
	strb	wzr, [x1, x0]
	add	x0, x0, 4096
	cmp	x0, x2
	bne	.L2
	mov	x0, 67104768
	add	x0, sp, x0
	strb	wzr, [x0, 4095]
	add	sp, sp, x12
	.cfi_def_cfa_offset 0
	ret
	.cfi_endproc
.LFE16:
	.size	touch_stack, .-touch_stack
	.align	2
	.p2align 4,,11
	.type	ack, %function
ack:
.LFB13:
	.cfi_startproc
	cbz	x0, .L176
	stp	x29, x30, [sp, -96]!
	.cfi_def_cfa_offset 96
	.cfi_offset 29, -96
	.cfi_offset 30, -88
	mov	x29, sp
	stp	x19, x20, [sp, 16]
	stp	x21, x22, [sp, 32]
	stp	x23, x24, [sp, 48]
	.cfi_offset 19, -80
	.cfi_offset 20, -72
	.cfi_offset 21, -64
	.cfi_offset 22, -56
	.cfi_offset 23, -48
	.cfi_offset 24, -40
	mov	x23, x0
	stp	x25, x26, [sp, 64]
	stp	x27, x28, [sp, 80]
	.cfi_offset 25, -32
	.cfi_offset 26, -24
	.cfi_offset 27, -16
	.cfi_offset 28, -8
	cbnz	x1, .L175
	sub	x26, x23, #1
	mov	x1, 1
	cbz	x26, .L7
.L186:
	cbnz	x1, .L64
	subs	x23, x23, #2
	mov	x1, 1
	beq	.L7
.L175:
	sub	x1, x1, #1
	cbnz	x1, .L177
	sub	x26, x23, #1
	mov	x1, 1
	mov	x19, x26
	cbz	x26, .L12
.L13:
	mov	x27, x19
	cmp	x1, 1
	bne	.L178
.L15:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L19
	.p2align 3,,7
.L20:
	mov	x28, x19
	cmp	x1, 1
	bne	.L179
.L22:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L26
	.p2align 3,,7
.L27:
	mov	x25, x19
	cmp	x1, 1
	bne	.L180
.L29:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L33
	.p2align 3,,7
.L34:
	mov	x24, x19
	cmp	x1, 1
	bne	.L181
.L36:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L40
	.p2align 3,,7
.L41:
	mov	x22, x19
	cmp	x1, 1
	bne	.L182
.L43:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L47
.L82:
	mov	x21, x19
.L50:
	subs	x19, x19, #1
	mov	x1, 1
	beq	.L54
.L170:
	mov	x20, x19
	sub	x1, x1, #1
.L192:
	mov	x0, x20
	sub	x20, x20, #1
	cbz	x1, .L84
.L184:
	sub	x1, x1, #1
	bl	ack
	mov	x1, x0
	cbnz	x20, .L59
	.p2align 3,,7
.L185:
	add	x1, x1, 1
	subs	x20, x19, #1
	beq	.L54
	cbnz	x1, .L183
	subs	x19, x19, #2
	mov	x1, 1
	bne	.L170
.L54:
	add	x1, x1, 1
	subs	x19, x21, #1
	beq	.L47
	cbnz	x1, .L48
	subs	x19, x21, #2
	mov	x1, 1
	beq	.L47
.L48:
	cmp	x1, 1
	beq	.L82
	sub	x1, x1, #2
	mov	x20, x19
	mov	x21, x19
	.p2align 3,,7
.L59:
	mov	x0, x20
	sub	x20, x20, #1
	cbnz	x1, .L184
.L84:
	mov	x1, 1
	cbnz	x20, .L59
	b	.L185
	.p2align 2,,3
.L47:
	add	x1, x1, 1
	subs	x19, x22, #1
	beq	.L40
	cbnz	x1, .L41
	subs	x19, x22, #2
	mov	x1, 1
	bne	.L41
.L40:
	add	x1, x1, 1
	subs	x19, x24, #1
	beq	.L33
	cbnz	x1, .L34
	subs	x19, x24, #2
	mov	x1, 1
	bne	.L34
.L33:
	add	x1, x1, 1
	subs	x19, x25, #1
	beq	.L26
	cbnz	x1, .L27
	subs	x19, x25, #2
	mov	x1, 1
	bne	.L27
.L26:
	add	x1, x1, 1
	subs	x19, x28, #1
	beq	.L19
	cbnz	x1, .L20
	subs	x19, x28, #2
	mov	x1, 1
	bne	.L20
.L19:
	add	x1, x1, 1
	subs	x19, x27, #1
	beq	.L12
	cbnz	x1, .L13
	subs	x19, x27, #2
	mov	x1, 1
	bne	.L13
.L12:
	add	x1, x1, 1
	cbnz	x26, .L186
.L7:
	ldp	x19, x20, [sp, 16]
	add	x0, x1, 1
	ldp	x21, x22, [sp, 32]
	ldp	x23, x24, [sp, 48]
	ldp	x25, x26, [sp, 64]
	ldp	x27, x28, [sp, 80]
	ldp	x29, x30, [sp], 96
	.cfi_remember_state
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 27
	.cfi_restore 28
	.cfi_restore 25
	.cfi_restore 26
	.cfi_restore 23
	.cfi_restore 24
	.cfi_restore 21
	.cfi_restore 22
	.cfi_restore 19
	.cfi_restore 20
	.cfi_def_cfa_offset 0
	ret
	.p2align 2,,3
.L182:
	.cfi_restore_state
	sub	x1, x1, #2
.L53:
	mov	x21, x19
	cbz	x1, .L50
	sub	x1, x1, #1
	mov	x20, x19
	b	.L59
	.p2align 2,,3
.L181:
	sub	x1, x1, #2
.L46:
	cbnz	x1, .L187
	mov	x22, x19
	b	.L43
	.p2align 2,,3
.L180:
	sub	x1, x1, #2
.L39:
	cbnz	x1, .L188
	mov	x24, x19
	b	.L36
	.p2align 2,,3
.L179:
	sub	x1, x1, #2
.L32:
	cbnz	x1, .L189
	mov	x25, x19
	b	.L29
	.p2align 2,,3
.L177:
	cmp	x1, 1
	bne	.L190
	mov	x27, x23
	mov	x19, x23
	sub	x26, x23, #1
	b	.L15
	.p2align 2,,3
.L178:
	sub	x1, x1, #2
.L25:
	cbnz	x1, .L191
	mov	x28, x19
	b	.L22
	.p2align 2,,3
.L176:
	.cfi_def_cfa_offset 0
	.cfi_restore 19
	.cfi_restore 20
	.cfi_restore 21
	.cfi_restore 22
	.cfi_restore 23
	.cfi_restore 24
	.cfi_restore 25
	.cfi_restore 26
	.cfi_restore 27
	.cfi_restore 28
	.cfi_restore 29
	.cfi_restore 30
	add	x0, x1, 1
	ret
.L64:
	.cfi_def_cfa_offset 96
	.cfi_offset 19, -80
	.cfi_offset 20, -72
	.cfi_offset 21, -64
	.cfi_offset 22, -56
	.cfi_offset 23, -48
	.cfi_offset 24, -40
	.cfi_offset 25, -32
	.cfi_offset 26, -24
	.cfi_offset 27, -16
	.cfi_offset 28, -8
	.cfi_offset 29, -96
	.cfi_offset 30, -88
	mov	x23, x26
	b	.L175
.L183:
	mov	x19, x20
	sub	x1, x1, #1
	b	.L192
.L187:
	sub	x1, x1, #1
	mov	x22, x19
	b	.L53
.L190:
	sub	x1, x1, #2
	mov	x27, x23
	mov	x19, x23
	sub	x26, x23, #1
	b	.L25
.L189:
	sub	x1, x1, #1
	mov	x25, x19
	b	.L39
.L188:
	sub	x1, x1, #1
	mov	x24, x19
	b	.L46
.L191:
	sub	x1, x1, #1
	mov	x28, x19
	b	.L32
	.cfi_endproc
.LFE13:
	.size	ack, .-ack
	.section	.rodata.str1.8,"aMS",@progbits,1
	.align	3
.LC0:
	.string	"m=%lld n=%lld result=%lld reps=%lld seconds=%.6f ns_per_rep=%.1f t_start=%.6f t_end=%.6f\n"
	.text
	.align	2
	.p2align 4,,11
	.type	worker, %function
worker:
.LFB17:
	.cfi_startproc
	stp	x29, x30, [sp, -112]!
	.cfi_def_cfa_offset 112
	.cfi_offset 29, -112
	.cfi_offset 30, -104
	mov	x29, sp
	stp	x19, x20, [sp, 16]
	.cfi_offset 19, -96
	.cfi_offset 20, -88
	mov	x20, 0
	stp	x21, x22, [sp, 32]
	.cfi_offset 21, -80
	.cfi_offset 22, -72
	add	x21, sp, 96
	str	x23, [sp, 48]
	str	d10, [sp, 56]
	stp	d8, d9, [sp, 64]
	.cfi_offset 23, -64
	.cfi_offset 74, -56
	.cfi_offset 72, -48
	.cfi_offset 73, -40
	bl	touch_stack
	adrp	x0, .LANCHOR0
	add	x19, x0, :lo12:.LANCHOR0
	mov	x1, x21
	ldr	x22, [x0, #:lo12:.LANCHOR0]
	str	x22, [sp, 80]
	ldr	x23, [x19, 8]
	mov	w0, 1
	str	x23, [sp, 88]
	bl	clock_gettime
	ldp	d8, d0, [sp, 96]
	adrp	x0, .LC1
	ldr	d10, [x19, 16]
	ldr	d9, [x0, #:lo12:.LC1]
	scvtf	d8, d8
	scvtf	d0, d0
	fmadd	d8, d0, d9, d8
	.p2align 3,,7
.L196:
	ldr	x2, [sp, 80]
	ldr	x19, [sp, 88]
	cbz	x2, .L194
.L195:
	mov	x0, x2
	sub	x2, x2, #1
	cbnz	x19, .L207
	mov	x19, 1
	cbnz	x2, .L195
.L194:
	mov	x1, x21
	mov	w0, 1
	bl	clock_gettime
	add	x20, x20, 1
	ldp	d3, d0, [sp, 96]
	scvtf	d0, d0
	scvtf	d3, d3
	fmadd	d3, d0, d9, d3
	fsub	d0, d3, d8
	fcmpe	d0, d10
	bmi	.L196
	mov	x0, 225833675390976
	scvtf	d4, x20
	movk	x0, 0x41cd, lsl 48
	fmov	d1, x0
	fmov	d2, d8
	add	x3, x19, 1
	fmul	d1, d0, d1
	mov	x2, x23
	mov	x1, x22
	mov	x4, x20
	adrp	x0, .LC0
	add	x0, x0, :lo12:.LC0
	fdiv	d1, d1, d4
	bl	printf
	ldp	x19, x20, [sp, 16]
	mov	x0, 0
	ldp	x21, x22, [sp, 32]
	ldr	x23, [sp, 48]
	ldr	d10, [sp, 56]
	ldp	d8, d9, [sp, 64]
	ldp	x29, x30, [sp], 112
	.cfi_remember_state
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 23
	.cfi_restore 21
	.cfi_restore 22
	.cfi_restore 19
	.cfi_restore 20
	.cfi_restore 74
	.cfi_restore 72
	.cfi_restore 73
	.cfi_def_cfa_offset 0
	ret
	.p2align 2,,3
.L207:
	.cfi_restore_state
	sub	x1, x19, #1
	bl	ack
	mov	x19, x0
	cbnz	x2, .L195
	b	.L194
	.cfi_endproc
.LFE17:
	.size	worker, .-worker
	.section	.rodata.str1.8
	.align	3
.LC2:
	.string	"usage: %s M N\n"
	.align	3
.LC3:
	.string	"%lld\n"
	.text
	.align	2
	.p2align 4,,11
	.global	ack_c_main
	.type	ack_c_main, %function
ack_c_main:
.LFB14:
	.cfi_startproc
	stp	x29, x30, [sp, -48]!
	.cfi_def_cfa_offset 48
	.cfi_offset 29, -48
	.cfi_offset 30, -40
	mov	x29, sp
	str	x19, [sp, 16]
	.cfi_offset 19, -32
	mov	x19, x1
	cmp	w0, 3
	beq	.L209
	adrp	x0, :got:stderr
	ldr	x0, [x0, :got_lo12:stderr]
	adrp	x1, .LC2
	ldr	x2, [x19]
	add	x1, x1, :lo12:.LC2
	ldr	x0, [x0]
	bl	fprintf
	ldr	x19, [sp, 16]
	mov	w0, 1
	ldp	x29, x30, [sp], 48
	.cfi_remember_state
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 19
	.cfi_def_cfa_offset 0
	ret
	.p2align 2,,3
.L209:
	.cfi_restore_state
	ldr	x0, [x19, 8]
	mov	w2, 10
	mov	x1, 0
	bl	strtoll
	mov	x3, x0
	ldr	x0, [x19, 16]
	mov	w2, 10
	mov	x1, 0
	str	x3, [sp, 32]
	bl	strtoll
	str	x0, [sp, 40]
	ldr	x2, [sp, 32]
	ldr	x1, [sp, 40]
	cbz	x2, .L211
.L212:
	mov	x0, x2
	sub	x2, x2, #1
	cbnz	x1, .L220
	mov	x1, 1
.L213:
	cbnz	x2, .L212
.L211:
	add	x1, x1, 1
	adrp	x0, .LC3
	add	x0, x0, :lo12:.LC3
	bl	printf
	ldr	x19, [sp, 16]
	mov	w0, 0
	ldp	x29, x30, [sp], 48
	.cfi_remember_state
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 19
	.cfi_def_cfa_offset 0
	ret
	.p2align 2,,3
.L220:
	.cfi_restore_state
	sub	x1, x1, #1
	bl	ack
	mov	x1, x0
	b	.L213
	.cfi_endproc
.LFE14:
	.size	ack_c_main, .-ack_c_main
	.section	.rodata.str1.8
	.align	3
.LC4:
	.string	"usage: %s M N SECONDS\n"
	.align	3
.LC5:
	.string	"cannot set a %ld-byte stack\n"
	.align	3
.LC6:
	.string	"pthread_create failed\n"
	.section	.text.startup,"ax",@progbits
	.align	2
	.p2align 4,,11
	.global	main
	.type	main, %function
main:
.LFB18:
	.cfi_startproc
	stp	x29, x30, [sp, -128]!
	.cfi_def_cfa_offset 128
	.cfi_offset 29, -128
	.cfi_offset 30, -120
	mov	x29, sp
	stp	x19, x20, [sp, 16]
	.cfi_offset 19, -112
	.cfi_offset 20, -104
	mov	x19, x1
	cmp	w0, 4
	beq	.L222
	adrp	x0, :got:stderr
	ldr	x0, [x0, :got_lo12:stderr]
	adrp	x1, .LC4
	ldr	x2, [x19]
	add	x1, x1, :lo12:.LC4
	ldr	x0, [x0]
	mov	w19, 1
	bl	fprintf
.L221:
	mov	w0, w19
	ldp	x19, x20, [sp, 16]
	ldp	x29, x30, [sp], 128
	.cfi_remember_state
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 19
	.cfi_restore 20
	.cfi_def_cfa_offset 0
	ret
.L222:
	.cfi_restore_state
	ldr	x0, [x19, 8]
	mov	w2, 10
	mov	x1, 0
	str	x21, [sp, 32]
	.cfi_offset 21, -96
	add	x20, sp, 64
	bl	strtoll
	adrp	x1, .LANCHOR0
	mov	w2, 10
	add	x21, x1, :lo12:.LANCHOR0
	str	x0, [x1, #:lo12:.LANCHOR0]
	mov	x1, 0
	ldr	x0, [x19, 16]
	bl	strtoll
	mov	x2, x0
	ldr	x0, [x19, 24]
	mov	x1, 0
	str	x2, [x21, 8]
	bl	strtod
	str	d0, [x21, 16]
	mov	x0, x20
	bl	pthread_attr_init
	mov	x0, x20
	mov	x1, 536870912
	bl	pthread_attr_setstacksize
	cbnz	w0, .L228
	mov	x1, x20
	add	x0, sp, 56
	adrp	x2, worker
	mov	x3, 0
	add	x2, x2, :lo12:worker
	bl	pthread_create
	mov	w19, w0
	cbnz	w0, .L229
	ldr	x0, [sp, 56]
	mov	x1, 0
	bl	pthread_join
	ldr	x21, [sp, 32]
	.cfi_remember_state
	.cfi_restore 21
	b	.L221
.L228:
	.cfi_restore_state
	adrp	x0, :got:stderr
	ldr	x0, [x0, :got_lo12:stderr]
	adrp	x1, .LC5
	mov	x2, 536870912
	add	x1, x1, :lo12:.LC5
	ldr	x0, [x0]
	bl	fprintf
.L225:
	ldr	x21, [sp, 32]
	.cfi_remember_state
	.cfi_restore 21
	mov	w19, 2
	b	.L221
.L229:
	.cfi_restore_state
	adrp	x3, :got:stderr
	ldr	x3, [x3, :got_lo12:stderr]
	adrp	x0, .LC6
	mov	x2, 22
	mov	x1, 1
	add	x0, x0, :lo12:.LC6
	ldr	x3, [x3]
	bl	fwrite
	b	.L225
	.cfi_endproc
.LFE18:
	.size	main, .-main
	.section	.rodata.cst8,"aM",@progbits,8
	.align	3
.LC1:
	.word	-400107883
	.word	1041313291
	.bss
	.align	3
	.set	.LANCHOR0,. + 0
	.type	arg_m, %object
	.size	arg_m, 8
arg_m:
	.zero	8
	.type	arg_n, %object
	.size	arg_n, 8
arg_n:
	.zero	8
	.type	target, %object
	.size	target, 8
target:
	.zero	8
	.ident	"GCC: (Debian 12.2.0-14+deb12u1) 12.2.0"
	.section	.note.GNU-stack,"",@progbits
