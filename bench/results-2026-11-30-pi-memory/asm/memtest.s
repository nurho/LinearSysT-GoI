	.arch armv8-a
	.file	"memtest.c"
	.text
	.align	2
	.p2align 4,,11
	.type	store_pass, %function
store_pass:
.LFB14:
	.cfi_startproc
	cbz	x1, .L2
	cbz	x2, .L3
	mov	x5, 31765
	mov	x6, 0
	movk	x5, 0x7f4a, lsl 16
	movk	x5, 0x79b9, lsl 32
	movk	x5, 0x9e37, lsl 48
	.p2align 3,,7
.L5:
	mov	x4, x6
	mov	x3, 0
	.p2align 3,,7
.L4:
	madd	x4, x4, x5, x3
	add	x3, x3, 1
	cmp	x2, x3
	bne	.L4
	str	x4, [x0, x6, lsl 3]
	add	x6, x6, 1
	cmp	x6, x1
	bne	.L5
.L2:
	ret
	.p2align 2,,3
.L3:
	str	x2, [x0, x2, lsl 3]
	add	x2, x2, 1
	cmp	x1, x2
	beq	.L2
	str	x2, [x0, x2, lsl 3]
	add	x2, x2, 1
	cmp	x1, x2
	bne	.L3
	b	.L2
	.cfi_endproc
.LFE14:
	.size	store_pass, .-store_pass
	.align	2
	.p2align 4,,11
	.type	sum_pass, %function
sum_pass:
.LFB15:
	.cfi_startproc
	mov	x2, x0
	mov	x0, 0
	cbz	x1, .L16
	add	x3, x2, x1, lsl 3
	.p2align 3,,7
.L18:
	ldr	x1, [x2], 8
	add	x0, x0, x1
	cmp	x2, x3
	bne	.L18
.L16:
	ret
	.cfi_endproc
.LFE15:
	.size	sum_pass, .-sum_pass
	.align	2
	.p2align 4,,11
	.type	recompute_pass, %function
recompute_pass:
.LFB16:
	.cfi_startproc
	mov	x6, x0
	mov	x5, 0
	mov	x0, 0
	cbz	x6, .L21
	mov	x4, 31765
	movk	x4, 0x7f4a, lsl 16
	movk	x4, 0x79b9, lsl 32
	movk	x4, 0x9e37, lsl 48
	.p2align 3,,7
.L22:
	mov	x3, x5
	mov	x2, 0
	cbz	x1, .L25
	.p2align 3,,7
.L24:
	madd	x3, x3, x4, x2
	add	x2, x2, 1
	cmp	x1, x2
	bne	.L24
.L25:
	add	x5, x5, 1
	add	x0, x0, x3
	cmp	x6, x5
	bne	.L22
.L21:
	ret
	.cfi_endproc
.LFE16:
	.size	recompute_pass, .-recompute_pass
	.section	.rodata.str1.8,"aMS",@progbits,1
	.align	3
.LC0:
	.string	"store"
	.align	3
.LC1:
	.string	"recompute"
	.align	3
.LC2:
	.string	"usage: %s store|recompute BYTES K SECONDS\n"
	.align	3
.LC3:
	.string	"cannot allocate %llu bytes\n"
	.align	3
.LC4:
	.string	"mode=%s bytes=%llu n=%llu k=%llu passes=%llu elements=%llu seconds=%.6f ns_per_element=%.4f pass_sum=%llu t_start=%.6f t_end=%.6f\n"
	.section	.text.startup,"ax",@progbits
	.align	2
	.p2align 4,,11
	.global	main
	.type	main, %function
main:
.LFB17:
	.cfi_startproc
	stp	x29, x30, [sp, -144]!
	.cfi_def_cfa_offset 144
	.cfi_offset 29, -144
	.cfi_offset 30, -136
	mov	x29, sp
	stp	x23, x24, [sp, 48]
	.cfi_offset 23, -96
	.cfi_offset 24, -88
	mov	x24, x1
	cmp	w0, 5
	bne	.L32
	stp	x19, x20, [sp, 16]
	.cfi_offset 20, -120
	.cfi_offset 19, -128
	adrp	x1, .LC0
	add	x1, x1, :lo12:.LC0
	ldr	x19, [x24, 8]
	stp	x21, x22, [sp, 32]
	.cfi_offset 22, -104
	.cfi_offset 21, -112
	mov	x0, x19
	stp	x25, x26, [sp, 64]
	.cfi_offset 26, -72
	.cfi_offset 25, -80
	str	x27, [sp, 80]
	.cfi_offset 27, -64
	stp	d8, d9, [sp, 96]
	.cfi_offset 73, -40
	.cfi_offset 72, -48
	bl	strcmp
	mov	w22, w0
	cbz	w0, .L33
	adrp	x1, .LC1
	mov	x0, x19
	add	x1, x1, :lo12:.LC1
	bl	strcmp
	cbnz	w0, .L45
	ldr	x0, [x24, 16]
	mov	w2, 10
	mov	x1, 0
	str	d10, [sp, 88]
	.cfi_offset 74, -56
	mov	x26, 0
	bl	strtoull
	mov	x27, x0
	lsr	x21, x0, 3
	mov	w2, 10
	ldr	x0, [x24, 24]
	mov	x1, 0
	bl	strtoull
	mov	x1, x0
	ldr	x0, [x24, 32]
	str	x1, [sp, 120]
	mov	x1, 0
	ldr	x23, [sp, 120]
	bl	strtod
	fmov	d9, d0
.L41:
	add	x25, sp, 128
	mov	w0, 1
	mov	x1, x25
	bl	clock_gettime
	ldp	d8, d0, [sp, 128]
	adrp	x0, .LC5
	mov	x20, 0
	ldr	d10, [x0, #:lo12:.LC5]
	scvtf	d8, d8
	scvtf	d0, d0
	fmadd	d8, d0, d10, d8
	.p2align 3,,7
.L38:
	mov	x1, x23
	mov	x0, x21
	cbz	w22, .L46
	bl	recompute_pass
	mov	x19, x0
.L37:
	mov	x1, x25
	mov	w0, 1
	bl	clock_gettime
	add	x20, x20, 1
	ldp	d3, d1, [sp, 128]
	scvtf	d3, d3
	scvtf	d1, d1
	fmadd	d3, d1, d10, d3
	fsub	d0, d3, d8
	fcmpe	d0, d9
	bmi	.L38
	mul	x6, x20, x21
	mov	x0, 225833675390976
	movk	x0, 0x41cd, lsl 48
	fmov	d1, x0
	ldr	x1, [x24, 8]
	fmul	d1, d0, d1
	ucvtf	d4, x6
	fmov	d2, d8
	mov	x7, x19
	mov	x2, x27
	mov	x5, x20
	mov	x3, x21
	mov	x4, x23
	adrp	x0, .LC4
	fdiv	d1, d1, d4
	add	x0, x0, :lo12:.LC4
	bl	printf
	mov	x0, x26
	bl	free
	ldp	x19, x20, [sp, 16]
	.cfi_restore 20
	.cfi_restore 19
	mov	w0, 0
	ldp	x21, x22, [sp, 32]
	.cfi_restore 22
	.cfi_restore 21
	ldp	x25, x26, [sp, 64]
	.cfi_restore 26
	.cfi_restore 25
	ldr	x27, [sp, 80]
	.cfi_restore 27
	ldp	d8, d9, [sp, 96]
	.cfi_restore 73
	.cfi_restore 72
	ldr	d10, [sp, 88]
	.cfi_restore 74
.L31:
	ldp	x23, x24, [sp, 48]
	ldp	x29, x30, [sp], 144
	.cfi_restore 30
	.cfi_restore 29
	.cfi_restore 23
	.cfi_restore 24
	.cfi_def_cfa_offset 0
	ret
.L33:
	.cfi_def_cfa_offset 144
	.cfi_offset 19, -128
	.cfi_offset 20, -120
	.cfi_offset 21, -112
	.cfi_offset 22, -104
	.cfi_offset 23, -96
	.cfi_offset 24, -88
	.cfi_offset 25, -80
	.cfi_offset 26, -72
	.cfi_offset 27, -64
	.cfi_offset 29, -144
	.cfi_offset 30, -136
	.cfi_offset 72, -48
	.cfi_offset 73, -40
	ldr	x0, [x24, 16]
	mov	w2, 10
	mov	x1, 0
	bl	strtoull
	and	x19, x0, -8
	mov	x27, x0
	lsr	x21, x0, 3
	ldr	x0, [x24, 24]
	mov	w2, 10
	mov	x1, 0
	bl	strtoull
	mov	x1, x0
	ldr	x0, [x24, 32]
	str	x1, [sp, 120]
	mov	x1, 0
	ldr	x23, [sp, 120]
	bl	strtod
	fmov	d9, d0
	add	x1, x19, 63
	and	x1, x1, -64
	mov	x0, 64
	bl	aligned_alloc
	mov	x26, x0
	cbz	x0, .L47
	mov	x2, x19
	mov	w1, 0
	str	d10, [sp, 88]
	.cfi_offset 74, -56
	bl	memset
	b	.L41
	.p2align 2,,3
.L46:
	mov	x2, x23
	mov	x1, x21
	mov	x0, x26
	bl	store_pass
	bl	sum_pass
	mov	x19, x0
	b	.L37
.L45:
	.cfi_restore 74
	ldp	x19, x20, [sp, 16]
	.cfi_restore 20
	.cfi_restore 19
	ldp	x21, x22, [sp, 32]
	.cfi_restore 22
	.cfi_restore 21
	ldp	x25, x26, [sp, 64]
	.cfi_restore 26
	.cfi_restore 25
	ldr	x27, [sp, 80]
	.cfi_restore 27
	ldp	d8, d9, [sp, 96]
	.cfi_restore 73
	.cfi_restore 72
.L32:
	adrp	x1, .LC2
	adrp	x0, :got:stderr
	ldr	x0, [x0, :got_lo12:stderr]
	add	x1, x1, :lo12:.LC2
	ldr	x2, [x24]
	ldr	x0, [x0]
	bl	fprintf
	mov	w0, 1
	b	.L31
.L47:
	.cfi_offset 19, -128
	.cfi_offset 20, -120
	.cfi_offset 21, -112
	.cfi_offset 22, -104
	.cfi_offset 25, -80
	.cfi_offset 26, -72
	.cfi_offset 27, -64
	.cfi_offset 72, -48
	.cfi_offset 73, -40
	adrp	x0, :got:stderr
	ldr	x0, [x0, :got_lo12:stderr]
	mov	x2, x27
	adrp	x1, .LC3
	add	x1, x1, :lo12:.LC3
	ldr	x0, [x0]
	bl	fprintf
	ldp	x19, x20, [sp, 16]
	.cfi_restore 20
	.cfi_restore 19
	mov	w0, 2
	ldp	x21, x22, [sp, 32]
	.cfi_restore 22
	.cfi_restore 21
	ldp	x25, x26, [sp, 64]
	.cfi_restore 26
	.cfi_restore 25
	ldr	x27, [sp, 80]
	.cfi_restore 27
	ldp	d8, d9, [sp, 96]
	.cfi_restore 73
	.cfi_restore 72
	b	.L31
	.cfi_endproc
.LFE17:
	.size	main, .-main
	.section	.rodata.cst8,"aM",@progbits,8
	.align	3
.LC5:
	.word	-400107883
	.word	1041313291
	.ident	"GCC: (Debian 12.2.0-14+deb12u1) 12.2.0"
	.section	.note.GNU-stack,"",@progbits
