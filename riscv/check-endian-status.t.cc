// See LICENSE for license details.

#include "config.h"
#include "processor.h"
#include "encoding.h"

#include <cinttypes>
#include <cstdio>
#include <iostream>

int main()
{
  const endianness_t endiannesses[] = {
    endianness_little,
#ifdef RISCV_ENABLE_DUAL_ENDIAN
    endianness_big,
#endif
  };
  bool ok = true;
  for (const char* isa : {"RV32I_Zicsr", "RV64I_Zicsr"}) {
    for (bool has_su : {false, true}) {
      for (auto endianness : endiannesses) {
        cfg_t cfg;
        cfg.isa = isa;
        cfg.priv = has_su ? "msu" : "m";
        cfg.endianness = endianness;
        processor_t proc(cfg.isa, cfg.priv, &cfg, nullptr, 0, false,
                         nullptr, std::cerr);

        reg_t status = proc.get_csr(CSR_MSTATUS);
        if (proc.get_const_xlen() == 32)
          status |= proc.get_csr(CSR_MSTATUSH) << 32;
        const reg_t mask = MSTATUS_MBE | MSTATUS_SBE | MSTATUS_UBE;
        const reg_t expected = endianness == endianness_big
          ? MSTATUS_MBE | (has_su ? MSTATUS_SBE | MSTATUS_UBE : 0) : 0;
        if ((status & mask) != expected) {
          fprintf(stderr, "%s %s %s-endian: status endian bits 0x%" PRIx64
                  ", expected 0x%" PRIx64 "\n", isa, cfg.priv,
                  endianness == endianness_big ? "big" : "little",
                  status & mask, expected);
          ok = false;
        }
      }
    }
  }
  return ok ? 0 : 1;
}
