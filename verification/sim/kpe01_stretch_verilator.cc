// KPE-01 Verilator capture harness for I2C clock-stretching regression tests.
//
// Compiles against either Rev 0.4 (USE_SRAM=0) or Rev 0.5 (USE_SRAM=1 with
// RM_IHPSG13_1P_256x32_c2_bm_bist behavioral model) kpe01_top.
//
// Features:
//   - Loads the program over the real SPI frame protocol (MAGIC/LOAD/COMMIT)
//   - Aligns CSV cycle 0 to the first clock edge after COMMIT completes
//     (debug_cfg == 1) so Rev 0.4 and Rev 0.5 traces compare cycle-for-cycle
//     even when Rev 0.5 takes extra cycles in cfg_n sync / SRAM S_WALK.
//   - Applies cycle-indexed pin scripts "<cycle>:<ui_hex>:<uio_hex>,..."
//   - Optional mid-run async reset + optional post-reset reload/rerun phase
//     in the same DUT instance to test hardware recovery.
//
// usage:
//   kpe01_stretch_verilator <prog.hex> <out.csv> <run_cycles> [ui_script]
//                           [--reset <start_cyc>:<dur_cyc>:<cfg_n>]
//                           [--reload <post_cycles> [post_ui_script]]
#include "Vkpe01_top.h"
#include "verilated.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <string>
#include <vector>

namespace {

[[noreturn]] void die(const std::string &m) {
  std::fprintf(stderr, "stretch_verilator FAIL: %s\n", m.c_str());
  std::exit(1);
}

std::vector<uint32_t> read_hex(const char *path) {
  std::ifstream f(path);
  if (!f) die(std::string("cannot open ") + path);
  std::vector<uint32_t> v;
  std::string l;
  while (std::getline(f, l)) {
    if (!l.empty()) v.push_back((uint32_t)std::stoul(l, nullptr, 16));
  }
  return v;
}

uint16_t crc_step(uint16_t c, uint8_t d) {
  uint16_t x = (uint16_t)(c ^ (uint16_t)(d << 8));
  for (int i = 0; i < 8; ++i)
    x = (x & 0x8000u) ? (uint16_t)((x << 1) ^ 0x1021u) : (uint16_t)(x << 1);
  return x;
}

std::map<int, std::pair<uint8_t, uint8_t>> parse_script(const std::string &s) {
  std::map<int, std::pair<uint8_t, uint8_t>> script;
  if (s.empty()) return script;
  size_t pos = 0;
  while (pos < s.size()) {
    size_t c = s.find(',', pos);
    if (c == std::string::npos) c = s.size();
    std::string item = s.substr(pos, c - pos);
    if (!item.empty()) {
      unsigned cyc = 0, ui = 0, uio = 0;
      if (std::sscanf(item.c_str(), "%u:%x:%x", &cyc, &ui, &uio) != 3)
        die("bad script item: " + item);
      script[(int)cyc] = {(uint8_t)ui, (uint8_t)uio};
    }
    pos = c + 1;
  }
  return script;
}

struct Rig {
  Vkpe01_top *dut = nullptr;
  uint8_t ui_in = 0;
  uint8_t uio_in = 0;

  void tick() {
    dut->ui_in = ui_in;
    dut->uio_in = uio_in;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
    dut->clk = 0;
    dut->eval();
  }

  void enter_cfg_reset(int reset_cycles = 4, int settle_cycles = 6) {
    // Hold cfg_n (uio_in[0]) low through reset and enough clocks after rst_n
    // rises for Rev 0.5's 2-FF cfg_n synchronizer + sample counter (3 cycles).
    dut->rst_n = 0;
    dut->ena = 1;
    ui_in = 0;
    uio_in = 0x00;
    for (int i = 0; i < reset_cycles; ++i) tick();
    dut->rst_n = 1;
    for (int i = 0; i < settle_cycles; ++i) tick();
  }

  uint8_t spi_xfer(uint8_t out) {
    uint8_t in = 0;
    for (int b = 0; b < 8; ++b) {
      uio_in = (uint8_t)((uio_in & ~0x04u) | (((out >> b) & 1u) ? 0x04u : 0u));
      for (int i = 0; i < 4; ++i) tick();
      uio_in = (uint8_t)(uio_in | 0x02u);
      for (int i = 0; i < 4; ++i) tick();
      if (dut->uio_out & 0x08u) in = (uint8_t)(in | (1u << b));
      uio_in = (uint8_t)(uio_in & ~0x02u);
      for (int i = 0; i < 4; ++i) tick();
    }
    return in;
  }

  uint8_t collect() {
    for (int i = 0; i < 8; ++i) {
      const uint8_t b = spi_xfer(0xFF);
      if (b != 0xFF) return b;
    }
    return 0xFF;
  }

  uint8_t frame(const std::vector<uint8_t> &body) {
    uint16_t c = 0xFFFF;
    for (uint8_t b : body) c = crc_step(c, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(c & 0xFF));
    (void)spi_xfer((uint8_t)(c >> 8));
    return collect();
  }

  int load_and_commit(const std::vector<uint32_t> &prog, uint8_t init_ui, uint8_t init_uio) {
    {
      std::vector<uint8_t> body = {0x00, 0x4B, 0x50, 0x45, 0x31};
      if (frame(body) != 0x00) die("magic frame rejected");
    }
    for (size_t base = 0; base < prog.size(); base += 8) {
      const size_t n = std::min<size_t>(8, prog.size() - base);
      std::vector<uint8_t> body = {0x01, (uint8_t)base, (uint8_t)n};
      for (size_t i = 0; i < n; ++i) {
        const uint32_t w = prog[base + i];
        body.push_back((uint8_t)w);
        body.push_back((uint8_t)(w >> 8));
        body.push_back((uint8_t)(w >> 16));
        body.push_back((uint8_t)(w >> 24));
      }
      if (frame(body) != 0x00) die("LOAD rejected");
    }
    // Send COMMIT frame body + CRC manually so we can stop at the exact cycle
    // debug_cfg transitions 0 -> 1, avoiding variable ACK polling delay.
    uint16_t img_crc = 0xFFFF;
    for (uint32_t w : prog) {
      img_crc = crc_step(img_crc, (uint8_t)w);
      img_crc = crc_step(img_crc, (uint8_t)(w >> 8));
      img_crc = crc_step(img_crc, (uint8_t)(w >> 16));
      img_crc = crc_step(img_crc, (uint8_t)(w >> 24));
    }
    std::vector<uint8_t> body = {0x02, (uint8_t)prog.size(), 0x00,
                                 (uint8_t)(img_crc & 0xFF), (uint8_t)(img_crc >> 8)};
    uint16_t fc = 0xFFFF;
    for (uint8_t b : body) fc = crc_step(fc, b);
    for (uint8_t b : body) (void)spi_xfer(b);
    (void)spi_xfer((uint8_t)(fc & 0xFF));
    (void)spi_xfer((uint8_t)(fc >> 8));

    // Wait for COMMIT to set debug_cfg == 1 (leaving configuration mode).
    int wait_cyc = 0;
    uint8_t ack = 0xFF;
    // Drive idle SPI clocks while watching debug_cfg rise.
    bool got_cfg = false;
    for (int i = 0; i < 64 && !got_cfg; ++i) {
      uint8_t in = 0;
      for (int b = 0; b < 8; ++b) {
        uio_in = (uint8_t)((uio_in & ~0x04u) | 0x04u);
        for (int k = 0; k < 4; ++k) {
          tick(); ++wait_cyc;
          if (dut->debug_cfg) { got_cfg = true; break; }
        }
        if (got_cfg) break;
        uio_in = (uint8_t)(uio_in | 0x02u);
        for (int k = 0; k < 4; ++k) {
          tick(); ++wait_cyc;
          if (dut->debug_cfg) { got_cfg = true; break; }
        }
        if (got_cfg) break;
        if (dut->uio_out & 0x08u) in = (uint8_t)(in | (1u << b));
        uio_in = (uint8_t)(uio_in & ~0x02u);
        for (int k = 0; k < 4; ++k) {
          tick(); ++wait_cyc;
          if (dut->debug_cfg) { got_cfg = true; break; }
        }
        if (got_cfg) break;
      }
      if (!got_cfg && in != 0xFF && ack == 0xFF) ack = in;
    }
    if (!got_cfg) {
      std::fprintf(stderr, "COMMIT failed: err=%u lstate=%u cfg=%u\n",
                   (unsigned)dut->debug_err, (unsigned)dut->debug_lstate,
                   (unsigned)dut->debug_cfg);
      die("COMMIT did not leave configuration mode");
    }
    // Wait: in Rev 0.4/0.5, the core starts on the exact clock edge where
    // prog_start pulses and configured asserts (cfg_mode drops immediately).
    // Apply initial run-phase pin values (e.g. pull-ups high) right now.
    ui_in = init_ui;
    uio_in = init_uio;
    return wait_cyc;
  }

  void write_row(std::FILE *f, int cyc, int phase) const {
    const unsigned uo = (unsigned)dut->uo_out;
    const unsigned uio_o = (unsigned)dut->uio_out;
    const unsigned uio_e = (unsigned)dut->uio_oe;
    const unsigned cstate = (unsigned)dut->debug_cstate;
    const unsigned pc = (unsigned)dut->debug_pc;
    const unsigned cfg = (unsigned)dut->debug_cfg;
    const unsigned rst = (unsigned)dut->rst_n;
    const unsigned od = (unsigned)dut->debug_cod;
    const unsigned scl_line = (uio_e & 0x01u) ? 0u : (uio_in & 0x01u);
    const unsigned sda_line = (uio_e & 0x02u) ? 0u : ((uio_in >> 1) & 0x01u);
    std::fprintf(f, "%d,%d,%02x,%02x,%02x,%02x,%02x,%02x,%u,%u,%u,%u,%u,%u\n",
                 phase, cyc, uo, uio_o, uio_e, ui_in, uio_in, od,
                 cstate, pc, cfg, rst, scl_line, sda_line);
  }
};

}  // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 4)
    die("usage: kpe01_stretch_verilator <prog.hex> <out.csv> <run_cycles> [ui_script] [--reset s:d:c] [--reload N [script]]");

  const auto prog = read_hex(argv[1]);
  const char *csv_path = argv[2];
  const int run_cycles = std::atoi(argv[3]);
  if (prog.empty() || prog.size() > 128) die("program must be 1..128 words");

  std::string script_str;
  bool do_reset = false;
  int reset_start = -1, reset_dur = 0;
  uint8_t reset_cfg_n = 0;
  bool do_reload = false;
  int post_cycles = 0;
  std::string post_script_str;

  int i = 4;
  if (i < argc && std::strncmp(argv[i], "--", 2) != 0) {
    script_str = argv[i++];
  }
  while (i < argc) {
    std::string arg(argv[i++]);
    if (arg == "--reset") {
      if (i >= argc) die("--reset requires <start>:<dur>:<cfg_n>");
      unsigned rs = 0, rd = 0, rc = 0;
      if (std::sscanf(argv[i++], "%u:%u:%u", &rs, &rd, &rc) != 3)
        die("bad --reset spec");
      do_reset = true;
      reset_start = (int)rs;
      reset_dur = (int)rd;
      reset_cfg_n = (uint8_t)(rc & 1u);
    } else if (arg == "--reload") {
      if (i >= argc) die("--reload requires <post_cycles>");
      do_reload = true;
      post_cycles = std::atoi(argv[i++]);
      if (i < argc && std::strncmp(argv[i], "--", 2) != 0) {
        post_script_str = argv[i++];
      }
    } else {
      die("unknown argument: " + arg);
    }
  }

  const auto script = parse_script(script_str);
  const auto post_script = parse_script(post_script_str);

  Rig rig;
  rig.dut = new Vkpe01_top;
  rig.dut->clk = 0;
  rig.enter_cfg_reset();

  uint8_t init_ui = 0x00, init_uio = 0x03;
  if (auto it = script.find(0); it != script.end()) {
    init_ui = it->second.first;
    init_uio = it->second.second;
  }
  const int commit_wait = rig.load_and_commit(prog, init_ui, init_uio);

  std::FILE *f = std::fopen(csv_path, "w");
  if (!f) die("cannot write csv");
  std::fprintf(f, "phase,cycle,uo_out,uio_out,uio_oe,ui_in,uio_in,od,cstate,pc,cfg,rst_n,scl_line,sda_line\n");

  // Phase 0: main execution (optionally with mid-run reset injection)
  for (int cyc = 0; cyc < run_cycles; ++cyc) {
    if (auto it = script.find(cyc); it != script.end()) {
      rig.ui_in = it->second.first;
      rig.uio_in = it->second.second;
    }
    if (do_reset && cyc >= reset_start && cyc < reset_start + reset_dur) {
      rig.dut->rst_n = 0;
      rig.uio_in = (uint8_t)((rig.uio_in & ~0x01u) | reset_cfg_n);
    } else if (do_reset && cyc >= reset_start + reset_dur) {
      rig.dut->rst_n = 1;
    }
    rig.tick();
    rig.write_row(f, cyc, 0);
  }

  const unsigned p0_uo = (unsigned)rig.dut->uo_out;
  const unsigned p0_cstate = (unsigned)rig.dut->debug_cstate;
  const unsigned p0_pc = (unsigned)rig.dut->debug_pc;
  const unsigned long long p0_regs = (unsigned long long)rig.dut->debug_cregs;
  const unsigned p0_oe = (unsigned)rig.dut->uio_oe;

  int p1_commit_wait = -1;
  unsigned p1_uo = 0, p1_cstate = 0, p1_pc = 0;
  unsigned long long p1_regs = 0;

  if (do_reload) {
    // Re-enter config mode via reset (exercises 2-FF cfg_n sync after reset)
    rig.enter_cfg_reset();
    uint8_t p_ui = 0x00, p_uio = 0x03;
    if (auto it = post_script.find(0); it != post_script.end()) {
      p_ui = it->second.first;
      p_uio = it->second.second;
    }
    p1_commit_wait = rig.load_and_commit(prog, p_ui, p_uio);
    for (int cyc = 0; cyc < post_cycles; ++cyc) {
      if (auto it = post_script.find(cyc); it != post_script.end()) {
        rig.ui_in = it->second.first;
        rig.uio_in = it->second.second;
      }
      rig.tick();
      rig.write_row(f, cyc, 1);
    }
    p1_uo = (unsigned)rig.dut->uo_out;
    p1_cstate = (unsigned)rig.dut->debug_cstate;
    p1_pc = (unsigned)rig.dut->debug_pc;
    p1_regs = (unsigned long long)rig.dut->debug_cregs;
  }

  std::fclose(f);
  std::printf("commit_wait=%d\n", commit_wait);
  std::printf("p0_uo=%02x p0_oe=%02x p0_cstate=%u p0_pc=%u p0_halted=%u p0_regs=%016llx\n",
              p0_uo, p0_oe, p0_cstate, p0_pc, (p0_cstate == 5u) ? 1u : 0u, p0_regs);
  if (do_reload) {
    std::printf("p1_commit_wait=%d\n", p1_commit_wait);
    std::printf("p1_uo=%02x p1_cstate=%u p1_pc=%u p1_halted=%u p1_regs=%016llx\n",
                p1_uo, p1_cstate, p1_pc, (p1_cstate == 5u) ? 1u : 0u, p1_regs);
  }
  delete rig.dut;
  return 0;
}
