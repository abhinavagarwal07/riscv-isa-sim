# A VU-mode access to sireg with mstateen0.CSRIND = 0 must raise
# illegal-instruction, not virtual-instruction.  With mstateen0.CSRIND and
# hstateen0.CSRIND both set, it must raise virtual-instruction.

#define MSTATEEN0 0x30c
#define HSTATEEN0 0x60c
#define SIREG 0x151
#define CAUSE_ILLEGAL_INSTRUCTION 2
#define CAUSE_VIRTUAL_INSTRUCTION 22

  .section .text.init
  .globl _start
_start:
  lla t0, handler
  csrw mtvec, t0

  # First pass: mstateen0 = 0
  csrw MSTATEEN0, zero
  li s0, 0
  li s1, CAUSE_ILLEGAL_INSTRUCTION
  j enter_vu

second_pass:
  # Set CSRIND in mstateen0 and hstateen0
  li s0, 1
  li t0, -1
  csrw MSTATEEN0, t0
  csrw HSTATEEN0, t0
  li s1, CAUSE_VIRTUAL_INSTRUCTION

enter_vu:
  li t0, 3 << 11
  csrc mstatus, t0          # MPP = U
  li t0, 1 << 39
  csrs mstatus, t0          # MPV = 1
  lla t0, vu_code
  csrw mepc, t0
  mret

vu_code:
  csrr t1, SIREG
  j fail                    # the access must trap

  .balign 4
handler:
  csrr t0, mepc
  lla t1, vu_code
  bne t0, t1, fail          # the trap must come from vu_code
  csrr t0, mcause
  bne t0, s1, fail
  beqz s0, second_pass
  li t1, 1
  j exit
fail:
  li t1, 3
exit:
  lla t0, tohost
  sw t1, 0(t0)
1:
  j 1b

.section .tohost,"aw",@progbits
.globl tohost
tohost:
  .dword 0
.globl fromhost
fromhost:
  .dword 0
