// KPE-01 Rev 0.4 loopback test: load a real program over the serial frame,
// read it back, commit and run it, through the Tiny Tapeout top level.
//
// usage: kpe01_loopback <prog.hex> [run_cycles]
#include "kpe01_top.cc"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>
#include <fstream>
#include <iostream>

namespace {
[[noreturn]] void die(const std::string &m) {
  std::fprintf(stderr, "loopback FAIL: %s\n", m.c_str());
  std::exit(1);
}
void check(bool ok, const std::string &what) {
  if (!ok) die(what);
  std::printf("  ok   %s\n", what.c_str());
}
std::vector<uint32_t> read_hex(const char *p) {
  std::ifstream f(p);
  if (!f) die(std::string("cannot open ") + p);
  std::vector<uint32_t> v;
  std::string l;
  while (std::getline(f, l)) {
    if (l.empty()) continue;
    v.push_back((uint32_t)std::stoul(l, nullptr, 16));
  }
  return v;
}
uint16_t crc_step(uint16_t c, uint8_t d) {
  uint16_t x = c ^ (uint16_t)(d << 8);
  for (int i = 0; i < 8; ++i) x = (x & 0x8000) ? (uint16_t)((x << 1) ^ 0x1021) : (uint16_t)(x << 1);
  return x;
}
}  // namespace

int main(int argc, char **argv) {
  if (argc < 2) die("usage: kpe01_loopback <prog.hex> [run_cycles]");
  const auto prog = read_hex(argv[1]);
  const int run_cycles = argc > 2 ? std::atoi(argv[2]) : 200;
  if (prog.empty() || prog.size() > 128) die("program must be 1..128 words");

  cxxrtl_design::p_kpe01__top top;
  uint8_t uio_in = 0;

  int we_pulses = 0;
  bool trace_states = false;
  bool trace_walk = false;
  bool trace_bits = false;
  std::vector<int> cur_bits;
  int last_ls = -1;
  unsigned last_rxb = 0xDEAD;  // sentinel: the first byte always prints
  int st_changes = 0;
  unsigned last_tdone = 0;
  unsigned last_stv = 99;
  int lstate_seen = -1;
  auto tick = [&]() {
    top.p_uio__in.set<uint32_t>(uio_in);
    top.step();
    if (top.p_debug__prog__we.get<uint32_t>() & 1u) ++we_pulses;
    if (trace_states) {
      const uint32_t d = top.p_debug__dbg.get<uint32_t>();
      const unsigned stv = d & 0x7, rxb = (d >> 3) & 0xFF;
      const unsigned pl  = (d >> 11) & 0x7, opv = (d >> 14) & 0xFF;
      const unsigned ec  = (d >> 22) & 0xFF;
      if (rxb != last_rxb) {
        std::printf("    rx=%02x st=%u op=%02x pay_len=%u err=%u\n", rxb, stv, opv, pl, ec);
        last_rxb = rxb;
        if (stv != last_stv) { ++st_changes; last_stv = stv; }
      }
    }
    if (trace_walk && top.p_debug__lstate.get<uint32_t>() == 5u)
      { const unsigned d = (unsigned)top.p_debug__crc.get<uint32_t>();
        std::printf("    walk rb_word=%u raddr=%02x rdata=%08x sticky=%u err=%u\n",
                  (unsigned)top.p_debug__rbword.get<uint32_t>(),
                  (unsigned)top.p_debug__raddr.get<uint32_t>(),
                  (unsigned)top.p_debug__rdata.get<uint32_t>(),
                  (d >> 15) & 1u, (d >> 7) & 0xFFu); }
    top.p_clk.set<bool>(true);
    top.step();
    top.p_clk.set<bool>(false);
    top.step();
  };

  top.p_clk.set<bool>(false);
  top.p_rst__n.set<bool>(false);
  top.p_ena.set<bool>(true);
  top.p_ui__in.set<uint32_t>(0);
  uio_in = 0x00;                    // cfg_n low: configuration mode
  top.step();
  for (int i = 0; i < 4; ++i) tick();
  top.p_rst__n.set<bool>(true);
  tick();
  std::printf("KPE-01 Rev 0.4 loopback, %zu words\n", prog.size());

  // ---- SPI mode 0 bit-bang -------------------------------------------
  auto spi_xfer = [&](uint8_t out) -> uint8_t {
    uint8_t in = 0;
    for (int b = 0; b < 8; ++b) {
      const bool bit = (out >> b) & 1;
      // SPI mode 0: the slave presents a bit on the falling edge and the host
      // samples it on the rising edge. Sampling before the rise put the sample
      // inside the loader's three-clock sck synchroniser, so bit 0 came back as
      // the previous bit and an ACK of 00 read as 01.
      uio_in = (uint8_t)((uio_in & ~0x04u) | (bit ? 0x04u : 0u));
      for (int i = 0; i < 4; ++i) tick();
      uio_in = (uint8_t)(uio_in | 0x02u);      // sck high
      for (int i = 0; i < 4; ++i) tick();
      const bool miso = top.p_uio__out.get<uint32_t>() & 0x08u;
      if (trace_bits) {
        cur_bits.push_back(miso ? 1 : 0);
        const int sc = (int)top.p_debug__sckcnt.get<uint32_t>();
        const int tc = (int)top.p_debug__txcnt.get<uint32_t>();
        std::printf("      bit %d miso=%d sck_fall=%d tx_done=%d err=%u lstate=%u\n", b, (int)miso, sc, tc,
                    (unsigned)top.p_debug__err.get<uint32_t>(),
                    (unsigned)top.p_debug__lstate.get<uint32_t>());
      }
      in = (uint8_t)(in | (miso ? (1u << b) : 0u));
      uio_in = (uint8_t)(uio_in & ~0x02u);     // sck low
      for (int i = 0; i < 4; ++i) tick();
    }
    return in;
  };

  // Full duplex: every transfer sends one byte and returns one byte. The reply
  // to a command comes back on the transfer after its last frame byte, so the
  // host collects it by sending an IDLE byte (0xFF). Nothing is discarded.
  const uint8_t IDLE = 0xFF;
  // The reply to a command arrives within a couple of transfers. Send the idle
  // byte until a real reply shows up; the idle byte is 0xFF and a status byte
  // is never 0xFF, so this needs no state machine.
  // Contract (docs/loader-protocol.md): a reply is queued when the command
  // completes, the shifter loads the next queued byte at the next byte
  // boundary, and the host reads that byte on the following transfer. So the
  // host flushes one transfer and reads the next one. No scanning for a value
  // that is not 0xFF, and no guessing how many transfers the reply needs.
  // The reply is a whole byte loaded at a byte boundary, never mid-transfer, so
  // an idle transfer can only ever return the idle byte. How many idle
  // transfers a reply needs depends on how long the command takes internally:
  // MAGIC arms in a cycle, COMMIT arms only after it has walked the image. The
  // host therefore sends idle transfers until a non-idle byte arrives, and the
  // count is recorded so the latency is measured rather than assumed.
  int last_collect_transfers = 0;
  auto collect = [&]() -> uint8_t {
    for (int i = 1; i <= 8; ++i) {
      const uint8_t b = spi_xfer(IDLE);
      if (b != IDLE) { last_collect_transfers = i; return b; }
    }
    last_collect_transfers = 8;
    return IDLE;
  };
  auto frame = [&](std::vector<uint8_t> const &body) -> uint8_t {
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    return collect();
  };

  // ---- magic ----------------------------------------------------------
  {
    std::printf("  magic frame, received bytes per transfer:\n");
    trace_states = true;
    const std::vector<uint8_t> body = {0x00, 0x4B, 0x50, 0x45, 0x31};
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) std::printf("    sent %02x got %02x\n", b, spi_xfer(b));
    std::printf("    sent %02x got %02x\n", (unsigned)(c & 0xFF), spi_xfer((uint8_t)(c & 0xFF)));
    std::printf("    sent %02x got %02x\n", (unsigned)(c >> 8), spi_xfer((uint8_t)(c >> 8)));
    const uint8_t ackb = collect();
    std::printf("    sent ff got %02x  <- status (after %d idle transfer(s))\n", ackb, last_collect_transfers);
    trace_states = false;
    const uint8_t st = ackb;
    check(st == 0x00, "magic frame accepted");
  }

  // ---- deliberately short frame ---------------------------------------
  // A LOAD frame announces four words but carries only two, then stops. The
  // loader is left mid-frame. Nothing else is clocked for long enough to trip
  // the inter-byte gap timeout, and the loader must report the fault and
  // recover rather than sit in a data state for ever.
  {
    std::vector<uint8_t> body = {0x01, 0x00, 0x04, 0xA0, 0x0F, 0x00, 0x38, 0x02, 0x00};
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    // Stop clocking entirely so the byte-gap counter can run out. The loader's
    // GAP parameter is 4096 clocks (docs/loader-protocol.md), so the harness
    // must idle for longer than that, not for a convenient round number.
    for (int i = 0; i < 4200; ++i) tick();
    const unsigned lstate_after = (unsigned)top.p_debug__lstate.get<uint32_t>();
    { const unsigned d = (unsigned)top.p_debug__crc.get<uint32_t>();
      std::printf("  short frame: after gap sticky=%u err=%u\n", (d >> 15) & 1u, (d >> 7) & 0xFFu); }
    // ask for STATUS and read the error code it reports
    uint16_t c2 = crc_step(0xFFFF, 0x05);
    (void)spi_xfer(0x05);
    (void)spi_xfer((uint8_t)(c2 & 0xFF));
    (void)spi_xfer((uint8_t)(c2 >> 8));
    const uint8_t ack = collect();
    uint8_t s0 = collect(), s1 = collect();
    uint8_t s2 = collect(), s3 = collect();
    std::printf("  short frame: lstate_after_gap=%u STATUS ack=%02x flags=%02x err=%02x len=%02x rsv=%02x\n",
                lstate_after, ack, s0, s1, s2, s3);
    check(ack == 0x00 || ack == 0x01, "short frame: loader answers STATUS");
    check((s0 & 0x01u) != 0, "short frame: loader reports an error");
    check(s1 == 0x08, "short frame: reported as incomplete LOAD payload (error 8)");
    check(lstate_after == 0u, "short frame: loader returned to the opcode state");
    // clear the fault before the real program is loaded
    uint16_t c3 = crc_step(0xFFFF, 0x7F);
    (void)spi_xfer(0x7F);
    (void)spi_xfer((uint8_t)(c3 & 0xFF));
    (void)spi_xfer((uint8_t)(c3 >> 8));
    (void)collect();
  }

  // ---- LOAD in chunks of up to 8 words --------------------------------
  trace_states = true;
  for (size_t base = 0; base < prog.size(); base += 8) {
    const size_t n = std::min<size_t>(8, prog.size() - base);
    std::vector<uint8_t> body = {0x01, (uint8_t)base, (uint8_t)n};
    for (size_t i = 0; i < n; ++i) {
      const uint32_t w = prog[base + i];
      body.push_back((uint8_t)(w));
      body.push_back((uint8_t)(w >> 8));
      body.push_back((uint8_t)(w >> 16));
      body.push_back((uint8_t)(w >> 24));
    }
    const uint8_t st = frame(body);
    trace_states = false;
    // A debug signal that never moves reads as "stuck" and hides the fault.
    // Fail loudly instead of trusting a state trace that did not change.
    if (base == 0) {
      check(st_changes >= 3, "loader state actually advances during a LOAD frame");
    }
    char msg[96];
    std::snprintf(msg, sizeof msg, "LOAD addr %zu len %zu accepted (writes=%u we=%d lstate=%u)",
                  base, n, (unsigned)top.p_debug__writes.get<uint32_t>(),
                  we_pulses, (unsigned)top.p_debug__lstate.get<uint32_t>());
    check(st == 0x00, msg);
  }

  // ---- READBACK before COMMIT ----------------------------------------
  trace_states = true;
  {
    std::vector<uint8_t> body = {0x04, 0x00, (uint8_t)prog.size()};
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    const uint8_t ack = collect();
    std::printf("  dbg readback: ack=%02x rsel=%u raddr=%02x rdata=%08x\n", ack,
                (unsigned)top.p_debug__prog__rsel.get<uint32_t>(),
                (unsigned)top.p_debug__prog__addr.get<uint32_t>(),
                (unsigned)top.p_debug__prog__rdata.get<uint32_t>());
    check(ack == 0x00, "READBACK acknowledged");
    bool same = true;
    for (size_t i = 0; i < prog.size(); ++i) {
      uint32_t w = 0;
      for (int k = 0; k < 4; ++k) w |= (uint32_t)collect() << (8 * k);
      if (w != prog[i]) {
        std::printf("  readback word %zu: got %08x want %08x\n", i, w, prog[i]);
        same = false;
      }
    }
    check(same, "READBACK matches the assembled program before COMMIT");
  }
  trace_states = false;

  // ---- STATUS, before COMMIT ------------------------------------------
  // STATUS is only reachable while the part is in configuration mode. COMMIT
  // hands the pads to the core, so after COMMIT the loader cannot be addressed
  // at all until the part is reset. Reading STATUS here is therefore the only
  // meaningful place for it.
  {
    uint16_t c = crc_step(0xFFFF, 0x05);
    (void)spi_xfer(0x05);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    const uint8_t ack = collect();
    uint8_t s0 = collect(), s1 = collect();
    uint8_t s2 = collect(), s3 = collect();
    std::printf("  STATUS ack=%02x flags=%02x err=%02x len=%02x rsv=%02x\n",
                ack, s0, s1, s2, s3);
    check(ack == 0x00, "STATUS acknowledged");
    check((s0 & 0x01u) == 0, "STATUS reports no error before COMMIT");
    check((s0 & 0x10u) == 0, "STATUS reports not configured before COMMIT");
    check(s1 == 0x00, "STATUS error code is clear before COMMIT");
  }

  // ---- COMMIT (also starts) ------------------------------------------
  {
    uint16_t c = 0xFFFF;
    for (uint32_t w : prog) {
      c = crc_step(c, (uint8_t)(w));
      c = crc_step(c, (uint8_t)(w >> 8));
      c = crc_step(c, (uint8_t)(w >> 16));
      c = crc_step(c, (uint8_t)(w >> 24));
    }
    std::vector<uint8_t> body = {0x02, (uint8_t)prog.size(), 0x00,
                                 (uint8_t)(c & 0xFF), (uint8_t)(c >> 8)};
    trace_walk = true;
    trace_bits = true;
    cur_bits.clear();
    const uint8_t st = frame(body);
    trace_bits = false;
    trace_walk = false;
    std::printf("  commit reply bits, transfer by transfer after the frame:\n");
    for (size_t t = 0; t + 8 <= cur_bits.size(); ++t) {
      if (t % 8) continue;
      unsigned v = 0;
      for (int b = 0; b < 8; ++b) v |= (unsigned)cur_bits[t + b] << b;
      std::printf("    transfer %2zu bits ", t / 8);
      for (int b = 0; b < 8; ++b) std::printf("%d", cur_bits[t + b]);
      std::printf(" = %02x\n", v);
    }
    {
      const unsigned d = (unsigned)top.p_debug__snap.get<uint32_t>();
      std::printf("  dbg commit reply=%02x after %d idle transfer(s)\n", st, last_collect_transfers);
      std::printf("  last boundary: tx_sel=%02x reply_left=%u reply_kind=%u ack_first=%u err=%u\n",
                  (d >> 16) & 0xFFu, (d >> 8) & 0xFFu, (d >> 6) & 0x3u, (d >> 5) & 1u, (d >> 8) & 0u);
      std::printf("  last boundary raw: err=%u ack_first=%u kind=%u left=%u sel=%02x\n",
                  (d >> 3) & 0xFFu, (d >> 11) & 1u, (d >> 12) & 0x3u, (d >> 14) & 0xFFu, (d >> 22) & 0xFFu);
    }
    for (int i = 0; i < 60; ++i) tick();
    std::printf("  dbg after commit: err=%u lstate=%u configured=%u halted=%d pc=%u\n",
                (unsigned)top.p_debug__err.get<uint32_t>(),
                (unsigned)top.p_debug__lstate.get<uint32_t>(),
                (unsigned)top.p_debug__cfg.get<uint32_t>(),
                (int)top.p_u__core_2e_halted.get<uint32_t>(),
                (unsigned)top.p_debug__pc.get<uint32_t>());
    check(st == 0x00 && top.p_debug__cfg.get<uint32_t>() == 1u,
          "COMMIT accepted the program and left configuration mode");

  }

  // ---- run and observe ------------------------------------------------
  // Both pad groups: uo_out is the dedicated outputs, uio_out is the
  // bidirectional pads. An assertion aimed only at uo_out would pass a design
  // that never drives the pads, and fail a program that only drives pads.
  int uo_changes = 0, uio_changes = 0, printed = 0;
  uint8_t prev_uo = (uint8_t)top.p_uo__out.get<uint32_t>();
  uint8_t prev_uio = (uint8_t)top.p_uio__out.get<uint32_t>();
  bool uo_seen_high = false, uio_seen_high = false, oe_seen = false;
  std::printf("  pin waveform (first 8 transitions):\n");
  for (int i = 0; i < run_cycles; ++i) {
    tick();
    const uint8_t uo  = (uint8_t)top.p_uo__out.get<uint32_t>();
    const uint8_t uio = (uint8_t)top.p_uio__out.get<uint32_t>();
    const uint8_t oe  = (uint8_t)top.p_uio__oe.get<uint32_t>();
    if (oe) oe_seen = true;
    if (uo != prev_uo) {
      ++uo_changes;
      if (uo) uo_seen_high = true;
      if (printed < 8) { std::printf("    cycle %4d uo_out %02x -> %02x\n", i, prev_uo, uo); ++printed; }
      prev_uo = uo;
    }
    if (uio != prev_uio) {
      ++uio_changes;
      if (uio) uio_seen_high = true;
      if (printed < 8) { std::printf("    cycle %4d uio_out %02x -> %02x (uio_oe=%02x)\n", i, prev_uio, uio, oe); ++printed; }
      prev_uio = uio;
    }
  }
  std::printf("  info after %d cycles: uo_changes=%d uio_changes=%d uio_oe_nonzero=%d halted=%d error=%d pc=%u\n",
              run_cycles, uo_changes, uio_changes, (int)oe_seen,
              (int)top.p_u__core_2e_halted.get<uint32_t>(),
              (int)top.p_u__core_2e_error.get<uint32_t>(),
              (unsigned)top.p_debug__pc.get<uint32_t>());
  check(uo_changes >= 2 && uo_seen_high, "the loaded program drove a dedicated uo_out pin");
  check(uio_changes >= 2 && uio_seen_high, "the loaded program drove a bidirectional uio pad");

  std::printf("LOOPBACK PASS\n");
  return 0;
}
