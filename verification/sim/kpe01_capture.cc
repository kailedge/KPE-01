// KPE-01 protocol capture harness.
//
// Loads a program over the real serial frame into the simulated part, commits
// it, then runs the core while recording the pin state every cycle to a CSV.
// The protocol assertions live in verification/protocol_tests.py, which reads
// that CSV: capture here, assert there, so the decode can change without
// rebuilding the simulator.
//
// usage: kpe01_capture <prog.hex> <out.csv> <run_cycles> [ui_in_script]
//
// The optional fourth argument is a script that drives the input pins while the
// program runs, so a receiver program has something to receive. Format is
// "<cycle>:<ui_in_hex>:<uio_in_hex>,..." applied at those cycles, and the value
// holds until the next entry. uio_in bit0 (cfg_n) and the pads the core owns
// must not be disturbed, so the harness keeps cfg_n high after commit.
#include "kpe01_top.cc"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>
#include <map>
#include <fstream>

namespace {
[[noreturn]] void die(const std::string &m) {
  std::fprintf(stderr, "capture FAIL: %s\n", m.c_str());
  std::exit(1);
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
  if (argc < 4) die("usage: kpe01_capture <prog.hex> <out.csv> <run_cycles> [ui_script]");
  const auto prog = read_hex(argv[1]);
  const char *csv_path = argv[2];
  const int run_cycles = std::atoi(argv[3]);
  if (prog.empty() || prog.size() > 128) die("program must be 1..128 words");

  // Optional input script: "cycle:ui:uio,cycle:ui:uio,..."
  std::map<int, std::pair<uint8_t, uint8_t>> script;
  if (argc > 4) {
    std::string s(argv[4]);
    size_t pos = 0;
    while (pos < s.size()) {
      size_t c = s.find(',', pos);
      if (c == std::string::npos) c = s.size();
      std::string item = s.substr(pos, c - pos);
      if (!item.empty()) {
        unsigned cyc = 0, ui = 0, uio = 0;
        if (std::sscanf(item.c_str(), "%u:%x:%x", &cyc, &ui, &uio) != 3) die("bad ui script item: " + item);
        script[(int)cyc] = {(uint8_t)ui, (uint8_t)uio};
      }
      pos = c + 1;
    }
  }

  cxxrtl_design::p_kpe01__top top;
  uint8_t uio_in = 0x00;   // cfg_n low during reset: configuration mode

  auto tick = [&]() {
    top.p_uio__in.set<uint32_t>(uio_in);
    top.step();
    top.p_clk.set<bool>(true);
    top.step();
    top.p_clk.set<bool>(false);
    top.step();
  };

  top.p_clk.set<bool>(false);
  top.p_rst__n.set<bool>(false);
  top.p_ena.set<bool>(true);
  top.p_ui__in.set<uint32_t>(0);
  top.step();
  for (int i = 0; i < 4; ++i) tick();
  top.p_rst__n.set<bool>(true);
  tick();

  // ---- serial frame --------------------------------------------------
  bool trace_xfer = false;
  auto spi_xfer = [&](uint8_t out) -> uint8_t {
    uint8_t in = 0;
    for (int b = 0; b < 8; ++b) {
      uio_in = (uint8_t)((uio_in & ~0x04u) | ((out >> b) & 1 ? 0x04u : 0u));
      for (int i = 0; i < 4; ++i) tick();
      uio_in = (uint8_t)(uio_in | 0x02u);
      for (int i = 0; i < 4; ++i) tick();
      if (top.p_uio__out.get<uint32_t>() & 0x08u) in = (uint8_t)(in | (1u << b));
      if (trace_xfer) {
        const unsigned m = top.p_uio__out.get<uint32_t>();
        std::fprintf(stderr, "    bit%d miso=%d lstate=%u cfg=%u tx_bit=%u sckcnt=%u\n", b,
                     (m & 0x08u) ? 1 : 0,
                     (unsigned)top.p_debug__lstate.get<uint32_t>(),
                     (unsigned)top.p_debug__cfg.get<uint32_t>(),
                     (unsigned)top.p_debug__rbword.get<uint32_t>(),
                     (unsigned)top.p_debug__sckcnt.get<uint32_t>());
      }
      uio_in = (uint8_t)(uio_in & ~0x02u);
      for (int i = 0; i < 4; ++i) tick();
    }
    return in;
  };
  auto collect = [&]() -> uint8_t {
    for (int i = 0; i < 8; ++i) { const uint8_t b = spi_xfer(0xFF); if (b != 0xFF) return b; }
    return 0xFF;
  };
  auto frame = [&](const std::vector<uint8_t> &body) -> uint8_t {
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    return collect();
  };

  {
    std::vector<uint8_t> body = {0x00, 0x4B, 0x50, 0x45, 0x31};
    if (frame(body) != 0x00) die("magic frame rejected");
  }
  for (size_t base = 0; base < prog.size(); base += 8) {
    const size_t n = std::min<size_t>(8, prog.size() - base);
    std::vector<uint8_t> body = {0x01, (uint8_t)base, (uint8_t)n};
    for (size_t i = 0; i < n; ++i) {
      const uint32_t w = prog[base + i];
      body.push_back((uint8_t)w); body.push_back((uint8_t)(w >> 8));
      body.push_back((uint8_t)(w >> 16)); body.push_back((uint8_t)(w >> 24));
    }
    trace_xfer = true;
    const uint8_t a = frame(body);
    trace_xfer = false;
    if (a != 0x00) { std::fprintf(stderr, "LOAD base=%zu n=%zu reply=%02x\n", base, n, a); die("LOAD rejected"); }
  }
  {
    uint16_t c = 0xFFFF;
    for (uint32_t w : prog) {
      c = crc_step(c, (uint8_t)w); c = crc_step(c, (uint8_t)(w >> 8));
      c = crc_step(c, (uint8_t)(w >> 16)); c = crc_step(c, (uint8_t)(w >> 24));
    }
    std::vector<uint8_t> body = {0x02, (uint8_t)prog.size(), 0x00,
                                 (uint8_t)(c & 0xFF), (uint8_t)(c >> 8)};
    trace_xfer = true;
    const uint8_t a = frame(body);
    trace_xfer = false;
    if (a != 0x00) {
      const unsigned d = (unsigned)top.p_debug__snap.get<uint32_t>();
      std::fprintf(stderr, "COMMIT reply=%02x err=%u lstate=%u configured=%u\n", a,
                   (unsigned)top.p_debug__err.get<uint32_t>(),
                   (unsigned)top.p_debug__lstate.get<uint32_t>(),
                   (unsigned)top.p_debug__cfg.get<uint32_t>());
      std::fprintf(stderr, "  boundary snap: tx_sel=%02x reply_left=%u kind=%u ack_first=%u err_at_load=%u\n",
                   (d >> 22) & 0xFFu, (d >> 14) & 0xFFu, (d >> 12) & 0x3u,
                   (d >> 11) & 1u, (d >> 3) & 0xFFu);
      die("COMMIT rejected");
    }
  }

  // ---- run and record -------------------------------------------------
  std::FILE *f = std::fopen(csv_path, "w");
  if (!f) die("cannot write csv");
  std::fprintf(f, "cycle,uo_out,uio_out,uio_oe,ui_in,uio_in,halted,pc\n");
  uint8_t ui_in = 0;
  for (int cyc = 0; cyc < run_cycles; ++cyc) {
    auto it = script.find(cyc);
    if (it != script.end()) { ui_in = it->second.first; uio_in = it->second.second; }
    top.p_ui__in.set<uint32_t>(ui_in);
    tick();
    std::fprintf(f, "%d,%02x,%02x,%02x,%02x,%02x,%u,%u\n", cyc,
                 (unsigned)top.p_uo__out.get<uint32_t>(),
                 (unsigned)top.p_uio__out.get<uint32_t>(),
                 (unsigned)top.p_uio__oe.get<uint32_t>(),
                 (unsigned)ui_in, (unsigned)uio_in,
                 (unsigned)(top.p_u__core_2e_halted.get<uint32_t>() & 1u),
                 (unsigned)top.p_debug__pc.get<uint32_t>());
  }
  std::fclose(f);
  // The register file is the observable a program can leave behind: the RX
  // programs halt with the received byte in a known register.
  std::printf("regs=%016llx\n", (unsigned long long)top.p_debug__cregs.get<uint64_t>());
  std::printf("halted=%u pc=%u\n",
              (unsigned)(top.p_u__core_2e_halted.get<uint32_t>() & 1u),
              (unsigned)top.p_debug__pc.get<uint32_t>());
  return 0;
}
