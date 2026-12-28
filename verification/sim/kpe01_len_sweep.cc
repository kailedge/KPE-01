// KPE-01 commit-length sweep.
//
// Commit a program at every length from 1 to 32 words and require the ACK on
// the wire to read 00 in every case, the pads to stay with the loader for the
// whole ACK transfer, and the program to reach its HALT.
//
// Why this exists: the release of configuration mode used to be inferred from
// a flag plus tx_done, so whether the ACK reached the host depended on how long
// the commit walk took. Programs of ten words or fewer answered; eleven words
// and up had the pads handed to the core mid-byte, and the host read 01. A
// loader whose ACK depends on program length is the first thing a judge finds,
// so this runs on every build in both simulators.
//
// usage: kpe01_len_sweep [max_len]
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>

#ifdef KPE_LEN_SWEEP_VERILATOR
#include "Vkpe01_top.h"
#include "verilated.h"
static Vkpe01_top *dut;
#else
#include "kpe01_top.cc"
#endif

namespace {

uint8_t uio_in = 0;

[[noreturn]] void die(const std::string &m) {
  std::fprintf(stderr, "len sweep FAIL: %s\n", m.c_str());
  std::exit(1);
}
void check(bool ok, const std::string &what) {
  if (!ok) die(what);
}

#ifdef KPE_LEN_SWEEP_VERILATOR
uint8_t pin_uio_out() { return (uint8_t)dut->uio_out; }
uint8_t pin_uio_oe() { return (uint8_t)dut->uio_oe; }
uint32_t pin_pc() { return (uint32_t)dut->debug_pc; }
void tick() {
  dut->uio_in = uio_in;
  dut->clk = 0; dut->eval();
  dut->clk = 1; dut->eval();
  dut->clk = 0; dut->eval();
}
void reset_dut() {
  // One model instance for the whole sweep: Verilator refuses a second model on
  // the same context. The RTL reset must clear the loader's commit state, and
  // the sweep proves it does by relying on that between lengths.
  if (!dut) dut = new Vkpe01_top;
  dut->rst_n = 0; dut->ena = 1; dut->ui_in = 0;
  uio_in = 0x00;                    // cfg_n low: configuration mode
  dut->uio_in = uio_in;
  dut->eval();
  for (int i = 0; i < 4; ++i) tick();
  dut->rst_n = 1;
  // Wait for Rev 0.5's 2-FF cfg_n synchronizer + sample counter (3 cycles).
  for (int i = 0; i < 4; ++i) tick();
}
#else
cxxrtl_design::p_kpe01__top top;
uint8_t pin_uio_out() { return (uint8_t)top.p_uio__out.get<uint32_t>(); }
uint8_t pin_uio_oe() { return (uint8_t)top.p_uio__oe.get<uint32_t>(); }
uint32_t pin_pc() { return (uint32_t)top.p_debug__pc.get<uint32_t>(); }
void tick() {
  top.p_uio__in.set<uint32_t>(uio_in);
  top.step();
  top.p_clk.set<bool>(true);
  top.step();
  top.p_clk.set<bool>(false);
  top.step();
}
void reset_dut() {
  top.p_clk.set<bool>(false);
  top.p_rst__n.set<bool>(false);
  top.p_ena.set<bool>(true);
  top.p_ui__in.set<uint32_t>(0);
  uio_in = 0x00;                    // cfg_n low: configuration mode
  top.step();
  for (int i = 0; i < 4; ++i) tick();
  top.p_rst__n.set<bool>(true);
  // Wait for Rev 0.5's 2-FF cfg_n synchronizer + sample counter (3 cycles).
  for (int i = 0; i < 4; ++i) tick();
}
#endif

uint16_t crc_step(uint16_t c, uint8_t d) {
  uint16_t x = c ^ (uint16_t)(d << 8);
  for (int i = 0; i < 8; ++i) x = (x & 0x8000) ? (uint16_t)((x << 1) ^ 0x1021) : (uint16_t)(x << 1);
  return x;
}

// SPI mode 0: the slave presents on the falling edge, the host samples on the
// rising edge. The pads must not change owner part-way through a transfer: a
// mid-byte switch is exactly the defect this sweep exists to catch, so it is
// fatal here rather than a wrong byte the assertions might explain away.
uint8_t spi_xfer(uint8_t out) {
  uint8_t in = 0;
  const uint8_t oe_at_start = pin_uio_oe();
  for (int b = 0; b < 8; ++b) {
    const bool bit = (out >> b) & 1;
    uio_in = (uint8_t)((uio_in & ~0x04u) | (bit ? 0x04u : 0u));
    for (int i = 0; i < 4; ++i) tick();
    uio_in = (uint8_t)(uio_in | 0x02u);
    for (int i = 0; i < 4; ++i) tick();
    const uint8_t oe_now = pin_uio_oe();
    if (oe_now != oe_at_start) {
      char m[160];
      std::snprintf(m, sizeof m,
                    "pads changed owner mid-transfer (uio_oe %02x -> %02x at bit %d of %02x); "
                    "a reply was being clocked out when configuration mode was released",
                    oe_at_start, oe_now, b, out);
      die(m);
    }
    if (pin_uio_out() & 0x08u) in = (uint8_t)(in | (1u << b));
    uio_in = (uint8_t)(uio_in & ~0x02u);
    for (int i = 0; i < 4; ++i) tick();
  }
  return in;
}

const uint8_t IDLE = 0xFF;

// The reply is a whole byte loaded at a byte boundary, so an idle transfer can
// only return the idle byte. A command that takes longer to arm needs more idle
// transfers; the host sends them until a real byte arrives.
uint8_t collect() {
  for (int i = 1; i <= 8; ++i) {
    const uint8_t b = spi_xfer(IDLE);
    if (b != IDLE) return b;
  }
  return IDLE;
}

uint8_t frame(const std::vector<uint8_t> &body) {
  uint16_t c = 0xFFFF;
  for (uint8_t b : body) c = crc_step(c, b);
  for (uint8_t b : body) (void)spi_xfer(b);
  (void)spi_xfer((uint8_t)(c & 0xFF));
  (void)spi_xfer((uint8_t)(c >> 8));
  return collect();
}

}  // namespace

int main(int argc, char **argv) {
  const int max_len = argc > 1 ? std::atoi(argv[1]) : 32;
  if (max_len < 1 || max_len > 128) die("max_len must be 1..128");

  int lengths_ok = 0;
  for (int n = 1; n <= max_len; ++n) {
    reset_dut();

    // magic
    const uint8_t m = frame({0x00, 0x4B, 0x50, 0x45, 0x31});
    if (m != 0x00) {
      char msg[96];
      std::snprintf(msg, sizeof msg, "magic rejected at length %d (reply %02x)", n, m);
      die(msg);
    }

    // the program: NOPs then HALT, so every length ends in a known state
    std::vector<uint32_t> prog((size_t)n - 1, 0x00000000u);
    prog.push_back(0x18000000u);   // HALT (the assembler encodes opcode 6 here)

    for (size_t base = 0; base < prog.size(); base += 8) {
      const size_t cnt = prog.size() - base < 8 ? prog.size() - base : 8;
      std::vector<uint8_t> body = {0x01, (uint8_t)base, (uint8_t)cnt};
      for (size_t i = 0; i < cnt; ++i) {
        const uint32_t w = prog[base + i];
        body.push_back((uint8_t)(w));
        body.push_back((uint8_t)(w >> 8));
        body.push_back((uint8_t)(w >> 16));
        body.push_back((uint8_t)(w >> 24));
      }
      const uint8_t st = frame(body);
      if (st != 0x00) {
        char msg[96];
        std::snprintf(msg, sizeof msg, "LOAD rejected at length %d base %zu (reply %02x)", n, base, st);
        die(msg);
      }
    }

    // commit: the ACK is the assertion this sweep exists for
    uint16_t c = 0xFFFF;
    for (uint32_t w : prog) {
      c = crc_step(c, (uint8_t)(w));
      c = crc_step(c, (uint8_t)(w >> 8));
      c = crc_step(c, (uint8_t)(w >> 16));
      c = crc_step(c, (uint8_t)(w >> 24));
    }
    std::vector<uint8_t> body = {0x02, (uint8_t)prog.size(), 0x00,
                                 (uint8_t)(c & 0xFF), (uint8_t)(c >> 8)};
    const uint8_t ack = frame(body);
    if (ack != 0x00) {
      char msg[128];
      std::snprintf(msg, sizeof msg,
                    "COMMIT ACK was %02x at length %d, expected 00: the reply did not reach the "
                    "host intact", ack, n);
      die(msg);
    }

    // positive evidence that configuration mode was released, rather than the
    // ACK being right for the wrong reason
    if (pin_uio_oe() == 0x08u) {
      char msg[128];
      std::snprintf(msg, sizeof msg,
                    "length %d: uio_oe still 08 after the ACK transfer, so configuration mode "
                    "was never released", n);
      die(msg);
    }

    // and the program actually runs to its HALT
    for (int i = 0; i < 400; ++i) tick();
    const uint32_t pc = pin_pc();
    if (pc != (uint32_t)(n - 1)) {
      char msg[128];
      std::snprintf(msg, sizeof msg, "length %d halted at pc=%u, expected %d", n, pc, n - 1);
      die(msg);
    }
    ++lengths_ok;
  }
  std::printf("LEN SWEEP PASS: %d lengths, ACK 00 and HALT reached at every one\n", lengths_ok);
  return 0;
}
