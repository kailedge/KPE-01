// KPE-01 Rev 0.3 Verilator harness.
//
// Second-simulator cross-check for the CXXRTL flow. It reads the same case
// directory format as verification/sim/kpe01_sim.cc and writes verilator.trace
// in the identical format, so the two traces can be compared line by line.
#include "Vkpe01_core.h"
#include "verilated.h"

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>
#include <fstream>
#include <sstream>
#include <iostream>

namespace {
std::string trim(const std::string &s) {
  size_t a = s.find_first_not_of(" \t\r\n");
  if (a == std::string::npos) return "";
  size_t b = s.find_last_not_of(" \t\r\n");
  return s.substr(a, b - a + 1);
}
[[noreturn]] void die(const std::string &m) {
  std::fprintf(stderr, "kpe01_tb_verilator: %s\n", m.c_str());
  std::exit(2);
}
std::vector<std::string> read_lines(const std::string &p) {
  std::ifstream f(p);
  if (!f) die("cannot open " + p);
  std::vector<std::string> o;
  std::string l;
  while (std::getline(f, l)) {
    l = trim(l);
    if (l.empty() || l[0] == '#') continue;
    o.push_back(l);
  }
  return o;
}
}  // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  if (argc != 2) die("usage: kpe01_tb_verilator <case_dir>");
  const std::string dir = argv[1];

  auto wl = read_lines(dir + "/prog.hex");
  auto il = read_lines(dir + "/inputs.txt");
  unsigned valid_words = 0, max_cycles = 1000, reset_cycles = 3, start_delay = 2;
  int intrude_cycle = -1;
  unsigned intrude_addr = 0, intrude_word = 0;
  for (const auto &l : read_lines(dir + "/meta.txt")) {
    std::istringstream ss(l);
    std::string k, v;
    ss >> k >> v;
    if (k.empty() || v.empty()) continue;
    unsigned n = (unsigned)std::stoul(v, nullptr, 0);
    if (k == "valid_words") valid_words = n;
    else if (k == "max_cycles") max_cycles = n;
    else if (k == "reset_cycles") reset_cycles = n;
    else if (k == "start_delay") start_delay = n;
    else if (k == "intrude_cycle") intrude_cycle = (int)n;
    else if (k == "intrude_addr") intrude_addr = n;
    else if (k == "intrude_word") intrude_word = n;
  }
  // Same port-width guard as the CXXRTL harness.
  if (valid_words > 0xFFu) die("valid_words does not fit the 8-bit port");
  std::vector<uint32_t> prog;
  for (auto &l : wl) prog.push_back((uint32_t)std::stoul(l, nullptr, 16));
  std::vector<std::pair<uint32_t, uint32_t>> inputs;
  for (auto &l : il) {
    std::istringstream ss(l);
    std::string a, b;
    ss >> a >> b;
    inputs.emplace_back((uint32_t)std::stoul(a, nullptr, 16),
                        (uint32_t)std::stoul(b, nullptr, 16));
  }

  Vkpe01_core *top = new Vkpe01_core;
  top->clk = 0; top->rst_n = 0; top->prog_we = 0; top->prog_start = 0;
  top->prog_addr = 0; top->prog_wdata = 0; top->prog_valid_words = 0;
  top->pins_in = 0; top->bidir_in = 0;
  top->eval();

  auto posedge = [&]() {
    top->clk = 1; top->eval();
    top->clk = 0; top->eval();
  };

  for (unsigned i = 0; i < reset_cycles; ++i) posedge();
  top->rst_n = 1; posedge();

  for (size_t i = 0; i < prog.size(); ++i) {
    top->prog_we = 1;
    top->prog_addr = (uint8_t)i;
    top->prog_wdata = prog[i];
    posedge();
  }
  top->prog_we = 0; top->prog_addr = 0; top->prog_wdata = 0;
  top->prog_valid_words = valid_words;
  for (unsigned i = 0; i < start_delay; ++i) posedge();
  top->prog_start = 1; posedge(); top->prog_start = 0;

  std::FILE *out = std::fopen((dir + "/verilator.trace").c_str(), "w");
  if (!out) die("cannot write verilator.trace");
  for (unsigned c = 0; c < max_cycles; ++c) {
    if (c < inputs.size()) {
      top->pins_in = (uint8_t)inputs[c].first;
      top->bidir_in = (uint8_t)inputs[c].second;
    } else { top->pins_in = 0; top->bidir_in = 0; }
    const bool intr = ((int)c == intrude_cycle);
    if (intr) { top->prog_we = 1; top->prog_addr = (uint8_t)intrude_addr;
                top->prog_wdata = intrude_word; }
    posedge();
    if (intr) { top->prog_we = 0; top->prog_addr = 0; top->prog_wdata = 0; }
    std::fprintf(out,
      "%u pc=%02x regs=%016llx z=%u out=%02x bout=%02x oe=%02x od=%02x halted=%u error=%u state=%u wd=%04x\n",
      c, (unsigned)top->debug_pc, (unsigned long long)top->debug_regs,
      (unsigned)top->z_flag, (unsigned)top->pins_out, (unsigned)top->bidir_out,
      (unsigned)top->bidir_oe, (unsigned)top->bidir_open_drain,
      (unsigned)top->halted, (unsigned)top->error,
      (unsigned)top->debug_state, (unsigned)top->debug_watchdog);
  }
  std::fclose(out);
  top->final();
  delete top;
  return 0;
}
