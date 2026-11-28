`timescale 1ns/1ps
module chk #(parameter GROUP = "ZB", parameter G = "IDENTITY", parameter int unsigned G_ARG = 1,
             parameter logic [63:0] G_LUT = '0, parameter bit CMP_ORIG = 0) (input logic clk, input logic rst_n,
             input logic q_valid, input logic q_is_update, input logic [15:0] q_idx, input logic [31:0] q_data);
    localparam int W = 16, K = 12, B = 16;
    logic iv, iu, ou; logic [14:0] ru, oru; logic [15:0] own, oown, en, oen; logic oor, oro;
    logic [191:0] set, oset; logic [3:0] reg_en, oreg, hi, ohi; logic [31:0] d, od; logic v, ov;
    salsa_pull #(.GROUP(GROUP), .G(G), .G_ARG(G_ARG), .G_LUT(G_LUT)) n (.clk, .rst_n, .q_valid, .q_is_update, .q_idx, .q_data,
        .iss_valid(v), .iss_update(iu), .iss_root_upd(ru), .iss_own_en(own), .iss_own_root(oor), .iss_bank_en(en),
        .iss_bank_set(set), .iss_reg_en(reg_en), .iss_hi(hi), .iss_data(d));
    generate if (CMP_ORIG) begin : o
        salsa_fen_pull_top #(.W(16), .K(12), .B(16), .DW(32), .IN_REG(1'b0), .ISS_REG(1'b0), .LEVEL(1'b1)) r (.clk, .rst_n, .q_valid, .q_is_write(q_is_update), .q_is_update, .q_idx, .q_data, .q_ready(), .iss_write(),
            .iss_valid(ov), .iss_update(ou), .iss_root_upd(oru), .iss_own_en(oown), .iss_own_root(oro), .iss_bank_en(oen),
            .iss_bank_set(oset), .iss_reg_en(oreg), .iss_hi(ohi), .iss_data(od));
    end endgenerate
    function automatic int gf(int h);
        case (G) "MUL": return (h * G_ARG) & 15; "XOR": return (h ^ G_ARG) & 15; "TABLE": return G_LUT[h*4 +: 4]; default: return h; endcase
    endfunction
    function automatic int op(int c, int r); return (GROUP == "F2") ? (c ^ r) : ((c + r) & 15); endfunction
    function automatic int nu2(int x); for (int i = 0; i < 16; i++) if (x >> i & 1) return i; return -1; endfunction
    int pend_idx [$]; bit pend_u [$]; int errs = 0, n_ok = 0;
    always @(posedge clk) if (rst_n && q_valid) begin pend_idx.push_back(q_idx); pend_u.push_back(q_is_update); end
    always @(posedge clk) begin
        #0.1;
        if (CMP_ORIG && rst_n) begin
            if ({v,iu,ru,own,oor,en,set,reg_en,hi,d} !== {ov,ou,oru,oown,oro,oen,oset,oreg,ohi,od}) begin
                errs++; if (errs < 4) $display("MISMATCH vs original at %0t", $time);
            end
        end
        if (rst_n && v) begin
            int x, u, hi_, lo, c; logic [15:0] een; logic [191:0] eset;
            x = pend_idx.pop_front(); u = pend_u.pop_front();
            hi_ = x >> 12; lo = x & 4095; c = gf(hi_); een = '0; eset = '0;
            if (!u) begin
                for (int v2 = lo; v2 != 0; v2 = v2 & (v2 - 1)) begin
                    int b; b = op(c, nu2(v2));
                    if (een[b]) begin errs++; $display("CONFLICT in reference"); end
                    een[b] = 1; eset[b*12 +: 12] = v2;
                end
            end else if (lo != 0) begin
                for (int v2 = lo; v2 != 0 && v2 < 4096; v2 = v2 + (v2 & -v2)) begin
                    int b; b = op(c, nu2(v2));
                    if (een[b]) begin errs++; $display("CONFLICT in reference"); end
                    een[b] = 1; eset[b*12 +: 12] = v2;
                end
            end
            if (en !== een || set !== eset) begin
                errs++; if (errs < 6) $display("%s/%s: x=%0d u=%0d en=%h exp=%h", GROUP, G, x, u, en, een);
            end else n_ok++;
        end
    end
endmodule
module tb_pp;
    logic clk = 0, rst_n = 0, q_valid = 0, q_is_update = 0; logic [15:0] q_idx = 0; logic [31:0] q_data = 0;
    always #2 clk = ~clk;
    chk #(.CMP_ORIG(1))                                     c0 (.*);
    chk #(.GROUP("ZB"), .G("MUL"), .G_ARG(5))               c1 (.*);
    chk #(.GROUP("F2"))                                     c2 (.*);
    chk #(.GROUP("F2"), .G("XOR"), .G_ARG(9))               c3 (.*);
    chk #(.GROUP("ZB"), .G("TABLE"), .G_LUT(64'h3b5f_0d71_9e24_c6a8)) c4 (.*);
    initial begin
        repeat (3) @(posedge clk); rst_n = 1;
        for (int i = 0; i < 200000; i++) begin
            @(negedge clk); q_valid = ($urandom_range(7) != 0); q_is_update = $urandom_range(1); q_idx = $urandom; q_data = $urandom;
        end
        @(negedge clk) q_valid = 0; repeat (4) @(posedge clk);
        $display("orig-equivalence+ZB/IDENTITY: ok %0d errs %0d", c0.n_ok, c0.errs);
        $display("ZB/MUL5: ok %0d errs %0d", c1.n_ok, c1.errs);
        $display("F2/IDENTITY: ok %0d errs %0d", c2.n_ok, c2.errs);
        $display("F2/XOR9: ok %0d errs %0d", c3.n_ok, c3.errs);
        $display("ZB/TABLE: ok %0d errs %0d", c4.n_ok, c4.errs);
        $finish;
    end
endmodule
