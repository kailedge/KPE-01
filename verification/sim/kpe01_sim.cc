// KPE-01 Rev 0.3 RTL simulation harness (Yosys CXXRTL).
//
// One invocation runs one case directory and writes rtl.trace. The reference
// model writes model.trace for the same case; the driver compares them line by
// line, every cycle.
//
// Case directory contents:
//   prog.hex    one 32-bit hexadecimal word per line (1..PROGRAM_DEPTH words)
//   inputs.txt  one line per cycle: "<pins_in_hex> <bidir_in_hex>"
//   meta.txt    "key value" lines: valid_words, max_cycles, reset_cycles,
//               start_delay
#include "kpe01_core.cc"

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

[[noreturn]] void die(const std::string &msg) {
  std::fprintf(stderr, "kpe01_sim: %s\n", msg.c_str());
  std::exit(2);
}

std::vector<std::string> read_lines(const std::string &path) {
  std::ifstream f(path);
  if (!f) die("cannot open " + path);
  std::vector<std::string> out;
  std::string line;
  while (std::getline(f, line)) {
    line = trim(line);
    if (line.empty()) continue;
    if (line[0] == '#') continue;
    out.push_back(line);
  }
  return out;
}

struct Meta {
  unsigned valid_words   = 0;
  unsigned max_cycles    = 1000;
  unsigned reset_cycles  = 3;
  unsigned start_delay   = 2;
  // Optional intrusion probe: assert prog_we with these values during the run
  // so a test can prove that writes are ignored while the core is running.
  int      intrude_cycle = -1;
  unsigned intrude_addr  = 0;
  unsigned intrude_word  = 0;
};

Meta read_meta(const std::string &path) {
  Meta m;
  for (const auto &line : read_lines(path)) {
    std::istringstream ss(line);
    std::string k, v;
    ss >> k >> v;
    if (k.empty() || v.empty()) continue;
    unsigned n = static_cast<unsigned>(std::stoul(v, nullptr, 0));
    if      (k == "valid_words")  m.valid_words  = n;
    else if (k == "max_cycles")   m.max_cycles   = n;
    else if (k == "reset_cycles") m.reset_cycles = n;
    else if (k == "start_delay")  m.start_delay  = n;
    else if (k == "intrude_cycle") m.intrude_cycle = static_cast<int>(n);
    else if (k == "intrude_addr")  m.intrude_addr  = n;
    else if (k == "intrude_word")  m.intrude_word  = n;
    else die("unknown meta key: " + k);
  }
  return m;
}

} // namespace

int main(int argc, char **argv) {
  if (argc != 2) die("usage: kpe01_sim <case_dir>");

  const std::string dir = argv[1];
  const auto word_lines = read_lines(dir + "/prog.hex");
  const auto in_lines   = read_lines(dir + "/inputs.txt");
  const Meta meta       = read_meta(dir + "/meta.txt");

  constexpr unsigned kDepth = 256;
  if (word_lines.empty())        die("empty program");
  if (word_lines.size() > kDepth) die("program larger than program memory");
  // valid_words is deliberately not checked here: out-of-range values are a
  // DUT behaviour under test (verification plan item 15), not a harness error.
  // valid_words must fit the port: $clog2(PROGRAM_DEPTH+1) bits, which is 8 at
  // depth 128. A value that does not fit is truncated by the simulator and two
  // simulators can truncate it differently, so it is rejected here.
  if (meta.valid_words > 0xFFu) die("valid_words does not fit the 8-bit port");

  std::vector<uint32_t> prog;
  for (const auto &l : word_lines) prog.push_back(static_cast<uint32_t>(std::stoul(l, nullptr, 16)));

  std::vector<std::pair<uint32_t, uint32_t>> inputs;
  for (const auto &l : in_lines) {
    std::istringstream ss(l);
    std::string a, b;
    ss >> a >> b;
    if (b.empty()) die("inputs.txt line needs two fields: " + l);
    inputs.emplace_back(static_cast<uint32_t>(std::stoul(a, nullptr, 16)),
                        static_cast<uint32_t>(std::stoul(b, nullptr, 16)));
  }

  cxxrtl_design::p_kpe01__core top;

  // CXXRTL commits an input change on the step after it is set, so the inputs
  // must be settled before the clock edge is applied. Driving the edge in the
  // same step as an input change drops that change for the cycle.
  auto posedge = [&]() {
    top.step();                      // settle inputs and combinational logic
    top.p_clk.set<bool>(true);
    top.step();
    top.p_clk.set<bool>(false);
    top.step();
  };

  // Quiescent inputs.
  top.p_clk.set<bool>(false);
  top.p_rst__n.set<bool>(false);
  top.p_prog__we.set<bool>(false);
  top.p_prog__start.set<bool>(false);
  top.p_prog__addr.set<uint32_t>(0);
  top.p_prog__wdata.set<uint32_t>(0);
  top.p_prog__valid__words.set<uint32_t>(0);
  // Rev 0.4 added a host read port for the loader; the core testbench leaves it
  // deselected so the core reads its own program counter as before.
  top.p_prog__rsel.set<bool>(false);
  top.p_prog__raddr.set<uint32_t>(0);
  top.p_pins__in.set<uint32_t>(0);
  top.p_bidir__in.set<uint32_t>(0);
  top.step();

  for (unsigned i = 0; i < meta.reset_cycles; ++i) posedge();
  top.p_rst__n.set<bool>(true);
  posedge();

  // Snapshot the post-reset state so the reset test can assert on it.
  {
    std::FILE *rf = std::fopen((dir + "/reset.trace").c_str(), "w");
    if (!rf) die("cannot write reset.trace");
    std::fprintf(rf,
      "0 pc=%02x regs=%016llx z=%u out=%02x bout=%02x oe=%02x od=%02x halted=%u error=%u state=%u wd=%04x\n",
      static_cast<unsigned>(top.p_debug__pc.get<uint32_t>()),
      static_cast<unsigned long long>(top.p_debug__regs.get<uint64_t>()),
      static_cast<unsigned>(top.p_z__flag.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_pins__out.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__out.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__oe.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__open__drain.get<uint32_t>()),
      static_cast<unsigned>(top.p_halted.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_error.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_debug__state.get<uint32_t>()),
      static_cast<unsigned>(top.p_debug__watchdog.get<uint32_t>()));
    std::fclose(rf);
  }

  // Load the program while the core is stopped.
  for (size_t i = 0; i < prog.size(); ++i) {
    top.p_prog__we.set<bool>(true);
    top.p_prog__addr.set<uint32_t>(static_cast<uint32_t>(i));
    top.p_prog__wdata.set<uint32_t>(prog[i]);
    posedge();
  }
  top.p_prog__we.set<bool>(false);
  top.p_prog__addr.set<uint32_t>(0);
  top.p_prog__wdata.set<uint32_t>(0);
  top.p_prog__valid__words.set<uint32_t>(meta.valid_words);

  for (unsigned i = 0; i < meta.start_delay; ++i) posedge();

  top.p_prog__start.set<bool>(true);
  posedge();
  top.p_prog__start.set<bool>(false);

  std::FILE *out = std::fopen((dir + "/rtl.trace").c_str(), "w");
  if (!out) die("cannot write rtl.trace");

  for (unsigned cycle = 0; cycle < meta.max_cycles; ++cycle) {
    if (cycle < inputs.size()) {
      top.p_pins__in.set<uint32_t>(inputs[cycle].first & 0xFFu);
      top.p_bidir__in.set<uint32_t>(inputs[cycle].second & 0xFFu);
    } else {
      top.p_pins__in.set<uint32_t>(0);
      top.p_bidir__in.set<uint32_t>(0);
    }
    const bool intrude = (static_cast<int>(cycle) == meta.intrude_cycle);
    if (intrude) {
      top.p_prog__we.set<bool>(true);
      top.p_prog__addr.set<uint32_t>(meta.intrude_addr);
      top.p_prog__wdata.set<uint32_t>(meta.intrude_word);
    }
    posedge();
    if (intrude) {
      top.p_prog__we.set<bool>(false);
      top.p_prog__addr.set<uint32_t>(0);
      top.p_prog__wdata.set<uint32_t>(0);
    }

    std::fprintf(out,
      "%u pc=%02x regs=%016llx z=%u out=%02x bout=%02x oe=%02x od=%02x halted=%u error=%u state=%u wd=%04x\n",
      cycle,
      static_cast<unsigned>(top.p_debug__pc.get<uint32_t>()),
      static_cast<unsigned long long>(top.p_debug__regs.get<uint64_t>()),
      static_cast<unsigned>(top.p_z__flag.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_pins__out.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__out.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__oe.get<uint32_t>()),
      static_cast<unsigned>(top.p_bidir__open__drain.get<uint32_t>()),
      static_cast<unsigned>(top.p_halted.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_error.get<uint32_t>() & 1u),
      static_cast<unsigned>(top.p_debug__state.get<uint32_t>()),
      static_cast<unsigned>(top.p_debug__watchdog.get<uint32_t>()));
  }
  std::fclose(out);
  return 0;
}
