// KPE-01 Rev 0.4 loopback, second simulator.
// This is deliberately a separate driver from the CXXRTL harness: two
// independently written drivers agreeing is stronger evidence than one driver
// run twice. Same sequence, same assertions.
#include "Vkpe01_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>
#include <fstream>

static Vkpe01_top *dut;
static uint8_t uio_in = 0;

[[noreturn]] static void die(const std::string &m) {
  std::fprintf(stderr, "verilator loopback FAIL: %s\n", m.c_str());
  std::exit(1);
}
static void check(bool ok, const std::string &what) {
  if (!ok) die(what);
  std::printf("  ok   %s\n", what.c_str());
}
static void tick() {
  dut->uio_in = uio_in;
  dut->clk = 0; dut->eval();
  dut->clk = 1; dut->eval();
  dut->clk = 0; dut->eval();
}
static uint16_t crc_step(uint16_t c, uint8_t d) {
  uint16_t x = c ^ (uint16_t)(d << 8);
  for (int i = 0; i < 8; ++i) x = (x & 0x8000) ? (uint16_t)((x << 1) ^ 0x1021) : (uint16_t)(x << 1);
  return x;
}
// SPI mode 0: present on the falling edge, sample on the rising edge.
static uint8_t spi_xfer(uint8_t out) {
  uint8_t in = 0;
  for (int b = 0; b < 8; ++b) {
    uio_in = (uint8_t)((uio_in & ~0x04u) | ((out >> b) & 1 ? 0x04u : 0u));
    for (int i = 0; i < 4; ++i) tick();
    uio_in = (uint8_t)(uio_in | 0x02u);
    for (int i = 0; i < 4; ++i) tick();
    if (dut->uio_out & 0x08u) in = (uint8_t)(in | (1u << b));
    uio_in = (uint8_t)(uio_in & ~0x02u);
    for (int i = 0; i < 4; ++i) tick();
  }
  return in;
}
static uint8_t collect() {
  for (int i = 0; i < 8; ++i) { const uint8_t b = spi_xfer(0xFF); if (b != 0xFF) return b; }
  return 0xFF;
}
static uint8_t frame(const std::vector<uint8_t> &body) {
  uint16_t c = 0xFFFF;
  for (uint8_t b : body) c = crc_step(c, b);
  for (uint8_t b : body) (void)spi_xfer(b);
  (void)spi_xfer((uint8_t)(c & 0xFF));
  (void)spi_xfer((uint8_t)(c >> 8));
  return collect();
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 2) die("usage: kpe01_loopback_verilator <prog.hex> [cycles]");
  std::vector<uint32_t> prog;
  { std::ifstream f(argv[1]); if (!f) die("cannot open program"); std::string l;
    while (std::getline(f, l)) if (!l.empty()) prog.push_back((uint32_t)std::stoul(l, nullptr, 16)); }
  const int run_cycles = argc > 2 ? std::atoi(argv[2]) : 4000;

  dut = new Vkpe01_top;
  dut->clk = 0; dut->rst_n = 0; dut->ena = 1; dut->ui_in = 0; uio_in = 0x00;
  for (int i = 0; i < 4; ++i) tick();
  dut->rst_n = 1; tick();
  std::printf("KPE-01 Rev 0.4 loopback (Verilator), %zu words\n", prog.size());

  {
    std::vector<uint8_t> body = {0x00, 0x4B, 0x50, 0x45, 0x31};
    const uint8_t ack = frame(body);
    std::printf("  magic ack=%02x\n", ack);
    check(ack == 0x00, "magic frame accepted");
  }
  for (size_t base = 0; base < prog.size(); base += 8) {
    const size_t n = std::min<size_t>(8, prog.size() - base);
    std::vector<uint8_t> body = {0x01, (uint8_t)base, (uint8_t)n};
    for (size_t i = 0; i < n; ++i) {
      const uint32_t w = prog[base + i];
      body.push_back((uint8_t)w); body.push_back((uint8_t)(w >> 8));
      body.push_back((uint8_t)(w >> 16)); body.push_back((uint8_t)(w >> 24));
    }
    const uint8_t ack = frame(body);
    char m[80]; std::snprintf(m, sizeof m, "LOAD addr %zu len %zu accepted", base, n);
    check(ack == 0x00, m);
  }
  {
    std::vector<uint8_t> body = {0x04, 0x00, (uint8_t)prog.size()};
    uint16_t c = 0xFFFF; for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF)); (void)spi_xfer((uint8_t)(c >> 8));
    const uint8_t ack = collect();
    check(ack == 0x00, "READBACK acknowledged");
    bool same = true;
    for (size_t i = 0; i < prog.size(); ++i) {
      uint32_t w = 0;
      for (int k = 0; k < 4; ++k) w |= (uint32_t)collect() << (8 * k);
      if (w != prog[i]) { std::printf("  word %zu got %08x want %08x\n", i, w, prog[i]); same = false; }
    }
    check(same, "READBACK matches the assembled program before COMMIT");
  }
  {
    uint16_t c = 0xFFFF;
    for (uint32_t w : prog) {
      c = crc_step(c, (uint8_t)w); c = crc_step(c, (uint8_t)(w >> 8));
      c = crc_step(c, (uint8_t)(w >> 16)); c = crc_step(c, (uint8_t)(w >> 24));
    }
    std::vector<uint8_t> body = {0x02, (uint8_t)prog.size(), 0x00,
                                 (uint8_t)(c & 0xFF), (uint8_t)(c >> 8)};
    const uint8_t ack = frame(body);
    std::printf("  commit ack=%02x configured=%u\n", ack, (unsigned)dut->debug_cfg);
    check(ack == 0x00 && dut->debug_cfg == 1u, "COMMIT accepted the program and left configuration mode");
  }
  int uo_changes = 0, uio_changes = 0;
  uint8_t puo = dut->uo_out, puio = dut->uio_out;
  for (int i = 0; i < run_cycles; ++i) {
    tick();
    if (dut->uo_out != puo) { ++uo_changes; puo = dut->uo_out; }
    if (dut->uio_out != puio) { ++uio_changes; puio = dut->uio_out; }
  }
  std::printf("  info: uo_changes=%d uio_changes=%d configured=%u pc=%u uio_oe=%02x\n",
              uo_changes, uio_changes, (unsigned)dut->debug_cfg,
              (unsigned)dut->debug_pc, (unsigned)dut->uio_oe);
  check(uo_changes >= 2, "the loaded program drove a dedicated uo_out pin");
  check(uio_changes >= 2, "the loaded program drove a bidirectional uio pad");
  std::printf("VERILATOR LOOPBACK PASS\n");
  return 0;
}
