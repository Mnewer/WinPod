@ Program entry for iOS 4.x armv6 (replaces crt1.o from the old SDKs).
@ iOS 4 dyld has no LC_MAIN (iOS 6+): it jumps to `start` via LC_UNIXTHREAD with
@ argc at [sp], then argv[], NULL, envp[], NULL, apple[] on the stack.
    .text
    .align 2
    .globl start
start:
    ldr     r0, [sp]            @ argc
    add     r1, sp, #4          @ argv
    add     r4, r0, #1
    add     r2, r1, r4, lsl #2  @ envp = argv + argc + 1
    bic     sp, sp, #7          @ 8-byte stack alignment (AAPCS)
    mov     r3, r2
1:  ldr     r4, [r3], #4        @ skip envp[] to reach apple[]
    teq     r4, #0
    bne     1b
    bl      _main
    b       _exit
