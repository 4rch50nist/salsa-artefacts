`timescale 1ns/1ps
module tb_frozen_equivalence;
  logic clk = 0, rst_n = 0, qv = 0, qw = 0; logic [15:0] qi = 0; logic [31:0] qd = 0;
  logic r1, v1, w1, r2, v2, w2; logic [15:0] e1, e2; logic [191:0] s1, s2; logic [3:0] g1, g2, h1, h2; logic [31:0] d1, d2;
  int mism = 0, n = 0;
  always #2 clk = ~clk;
  salsa_fen_pull_top #(.W(16), .K(12), .B(16), .DW(32)) f (.clk, .rst_n, .q_valid(qv), .q_is_write(qw), .q_idx(qi), .q_data(qd), .q_ready(r1),
    .iss_valid(v1), .iss_write(w1), .iss_bank_en(e1), .iss_bank_set(s1), .iss_reg_en(g1), .iss_hi(h1), .iss_data(d1));
  salsa_fen_pull_top_zcu #(.W(16), .K(12), .B(16), .DW(32), .IN_REG(1'b1), .ISS_REG(1'b1)) z (.clk, .rst_n, .q_valid(qv), .q_is_write(qw), .q_idx(qi), .q_data(qd), .q_ready(r2),
    .iss_valid(v2), .iss_write(w2), .iss_bank_en(e2), .iss_bank_set(s2), .iss_reg_en(g2), .iss_hi(h2), .iss_data(d2));
  always @(posedge clk) begin
    #0.1;
    if (rst_n) begin
      n++;
      if ({r1,v1,w1,e1,s1,g1,h1,d1} !== {r2,v2,w2,e2,s2,g2,h2,d2}) begin mism++; if (mism < 4) $display("mismatch at %0t", $time); end
    end
  end
  initial begin
    repeat (3) @(posedge clk); rst_n = 1;
    for (int i = 0; i < 1000000; i++) begin
      @(negedge clk); qv = ($urandom_range(7) != 0); qw = $urandom_range(1); qi = $urandom; qd = $urandom;
    end
    repeat (6) @(posedge clk);
    $display("cycles compared %0d, mismatches %0d", n, mism);
    $finish;
  end
endmodule
