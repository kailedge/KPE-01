`default_nettype none
// Standalone check of the loader's crc_step over a program image.
// This isolates the CRC step from the commit walk: if the step is correct
// here, any disagreement in the walk is the walk feeding it the wrong bytes.
module tb_crc;
  function automatic logic [15:0] crc_step(input logic [15:0] c, input logic [7:0] d);
    logic [15:0] x; integer i;
    begin
      x = c ^ {d, 8'h00};
      for (i = 0; i < 8; i = i + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
      crc_step = x;
    end
  endfunction

  logic [31:0] w [0:127];
  logic [15:0] c;
  integer n, k;
  string path;

  initial begin
    if (!$value$plusargs("prog=%s", path)) begin $display("need +prog=<hex>"); $finish; end
    for (k = 0; k < 128; k = k + 1) w[k] = 32'h0;
    $readmemh(path, w);
    n = 0;
    while (n < 128 && w[n] != 32'h0) n = n + 1;
    c = 16'hFFFF;
    for (k = 0; k < n; k = k + 1) begin
      c = crc_step(c, w[k][7:0]);
      c = crc_step(c, w[k][15:8]);
      c = crc_step(c, w[k][23:16]);
      c = crc_step(c, w[k][31:24]);
      $display("  word %0d = %08x  running crc = %04x", k, w[k], c);
    end
    $display("STANDALONE CRC over %0d words = %04x", n, c);
    $finish;
  end
endmodule

`default_nettype wire
