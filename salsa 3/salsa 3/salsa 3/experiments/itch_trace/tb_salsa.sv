`timescale 1ns/1ps

module salsa_trace_reader #(
    parameter int unsigned W  = 16,
    parameter int unsigned DW = 32
) (
    input  wire logic          clk,
    input  wire logic          rst_n,
    input  wire logic          q_ready,
    output logic               q_valid,
    output logic               q_is_write,
    output logic [W-1:0]       q_idx,
    output logic [DW-1:0]      q_data,
    output logic               done
);
    localparam int unsigned LMAX = 256;
    int     fd = 0, ncols = 0, nreq = 0, lineno = 0;
    string  path;
    reg [8*LMAX-1:0] line;
    function automatic int fields(input reg [8*LMAX-1:0] l);
        int n = 1;
        for (int i = 0; i < LMAX; i++) if (l[8*i +: 8] == ",") n++;
        return n;
    endfunction
    function automatic bit starts_seq(input reg [8*LMAX-1:0] l);
        int top = -1;
        for (int i = LMAX - 1; i >= 0 && top < 0; i--) if (l[8*i +: 8] != 0) top = i;
        return top >= 2 && l[8*top +: 8] == "s" && l[8*(top-1) +: 8] == "e"
                        && l[8*(top-2) +: 8] == "q";
    endfunction
    initial begin
        q_valid = 0; q_is_write = 0; q_idx = '0; q_data = '0; done = 0;
        if (!$value$plusargs("TRACE_CSV=%s", path)) path = "trace.csv";
        fd = $fopen(path, "r");
        if (fd == 0) $fatal(1, "salsa_trace_reader: cannot open %s", path);
        if ($fgets(line, fd) == 0) $fatal(1, "salsa_trace_reader: %s is empty", path);
        lineno = 1;
        ncols  = fields(line);
        if (!starts_seq(line) || (ncols != 2 && ncols != 3))
            $fatal(1, "salsa_trace_reader: header must be seq,idx or seq,idx,delta, got: %0s", line);
    end
    always @(posedge clk) begin
        if (!rst_n) begin
            q_valid <= 0;
        end else if (!done && (!q_valid || q_ready)) begin
            int seq, idx, delta, got, eof;
            got = 0; eof = 0;
            got = $fscanf(fd, "%d,%d,%d", seq, idx, delta);
            if (got < 0) got = 0;
            lineno++;
            if (got == 0) begin
                q_valid <= 0;
                done    <= 1;
                $fclose(fd);
                $display("salsa_trace_reader: %0d requests from %s", nreq, path);
            end else begin
                if (got != ncols)
                    $fatal(1, "salsa_trace_reader: line %0d has %0d fields, header has %0d",
                           lineno, got, ncols);
                if (seq != nreq)
                    $fatal(1, "salsa_trace_reader: line %0d seq %0d, expected %0d", lineno, seq, nreq);
                if (idx < 0 || idx >= (1 << W))
                    $fatal(1, "salsa_trace_reader: line %0d idx %0d outside %0d bits", lineno, idx, W);
                q_valid    <= 1;
                q_is_write <= 0;
                q_idx      <= idx[W-1:0];
                q_data     <= (ncols == 3) ? DW'(delta) : '0;
                nreq++;
            end
        end
    end
endmodule

module salsa_output_writer #(
    parameter int unsigned W = 16,
    parameter int unsigned K = 12,
    parameter int unsigned B = 16
) (
    input  wire logic             clk,
    input  wire logic             rst_n,
    input  wire logic             iss_valid,
    input  wire logic             iss_write,
    input  wire logic [B-1:0]     iss_bank_en,
    input  wire logic [B*K-1:0]   iss_bank_set
);
    int     fd = 0;
    string  path;
    longint seq = 0, cycle = 0, rows = 0;
    initial begin
        if (!$value$plusargs("OUTPUT_CSV=%s", path)) path = "output.csv";
        fd = $fopen(path, "w");
        if (fd == 0) $fatal(1, "salsa_output_writer: cannot open %s", path);
        $fwrite(fd, "seq,cycle,write,bank,rank,set\n");
    end
    always @(posedge clk) begin
        if (!rst_n) cycle <= 0;
        else begin
            cycle <= cycle + 1;
            if (iss_valid) begin
                for (int unsigned b = 0; b < B; b++)
                    if (iss_bank_en[b]) begin
                        logic [K-1:0] s;
                        int           r;
                        s = iss_bank_set[b*K +: K];
                        r = 0;
                        for (int unsigned j = 0; j < K; j++) r += s[j];
                        $fwrite(fd, "%0d,%0d,%0d,%0d,%0d,%0d\n", seq, cycle, iss_write, b, r, s);
                        rows++;
                    end
                seq++;
            end
        end
    end
    final begin
        if (fd != 0) $fclose(fd);
        $display("salsa_output_writer: %0d requests, %0d rows -> %s", seq, rows, path);
    end
endmodule

module tb_salsa;
    localparam int W = 16, K = 12, B = 16, DW = 32;
    localparam int PW = 16 * K;
    logic clk = 0, rst_n = 0, done;
    logic q_valid, q_is_write, q_ready; logic [W-1:0] q_idx; logic [DW-1:0] q_data;
    logic iss_valid, iss_last, iss_write; logic [B-1:0] iss_bank_en; logic [B*K-1:0] iss_bank_set;
    logic [W-K-1:0] iss_reg_en, iss_hi; logic [DW-1:0] iss_data;
    always #2 clk = ~clk;
    salsa_trace_reader #(.W(W), .DW(DW)) rd (.clk, .rst_n, .q_ready, .q_valid, .q_is_write, .q_idx, .q_data, .done);
`ifdef XOR
    xor_fen_top #(.W(W), .K(K), .B(B), .DW(DW)) dut (.*);
    function automatic int xb(int x); return (x ^ (x >> 4) ^ (x >> 8) ^ (x >> 12)) & 15; endfunction
    function automatic logic [PW-1:0] pack(input logic [PW-1:0] a, input int n);
        logic [15:0] t;
        for (int i = 1; i < n; i++)
            for (int j = i; j > 0; j--)
                if (a[(j-1)*16 +: 16] > a[j*16 +: 16]) begin
                    t = a[j*16 +: 16]; a[j*16 +: 16] = a[(j-1)*16 +: 16]; a[(j-1)*16 +: 16] = t;
                end
        for (int i = n; i < K; i++) a[i*16 +: 16] = '0;
        return a;
    endfunction
    logic [PW-1:0] exp_set [$];
    int exp_n [$], exp_roots [$], exp_waves [$];
    always @(posedge clk) if (rst_n && q_valid && q_ready) begin
        int p, lo, hi, n, load[16], roots, waves, steps, w;
        logic [PW-1:0] a;
        w = q_is_write; p = q_idx; roots = 0; steps = 0; n = 0; a = '0;
        for (int i = 0; i < 16; i++) load[i] = 0;
        while (p > 0 && !(w && steps > 0)) begin
            steps++;
            lo = p & 4095; hi = p >> 12;
            if (lo != 0) begin a[n*16 +: 16] = p[15:0]; n++; load[xb(p)]++; end
            else roots |= (hi & -hi);
            p -= p & -p;
        end
        waves = 1;
        for (int i = 0; i < 16; i++) if (load[i] > waves) waves = load[i];
        exp_set.push_back(pack(a, n)); exp_n.push_back(n); exp_roots.push_back(roots); exp_waves.push_back(waves);
    end
    int err = 0, nreq = 0, extra = 0, first_cyc = -1, last_cyc = 0, cyc = 0, bad_place = 0;
    int whist [1:12];
    logic [PW-1:0] g = '0;
    int gn = 0, wave = 0, roots_seen = 0;
    always @(posedge clk) cyc <= cyc + 1;
    always @(posedge clk) begin
      #0.1;
      if (rst_n && iss_valid) begin
        if (first_cyc < 0) first_cyc = cyc;
        last_cyc = cyc;
        wave++;
        if (wave == 1) roots_seen = iss_reg_en; else if (iss_reg_en != 0) err++;
        for (int b = 0; b < B; b++) if (iss_bank_en[b]) begin
            int s, x;
            s = iss_bank_set[b*K +: K];
            x = (s << 4) | (b ^ ((s ^ (s >> 4) ^ (s >> 8)) & 15));
            if (xb(x) != b || (x >> 4) != s) bad_place++;
            if (gn < K) g[gn*16 +: 16] = x[15:0];
            gn++;
        end
        if (iss_last) begin
            int en, er, ew; logic [PW-1:0] es;
            es = exp_set.pop_front(); en = exp_n.pop_front(); er = exp_roots.pop_front(); ew = exp_waves.pop_front();
            if (gn != en || pack(g, gn) != es || roots_seen != er) begin
                err++; if (err < 5) $display("MISMATCH request %0d: got %0d nodes, expected %0d", nreq, gn, en);
            end
            if (wave != ew) begin err++; if (err < 5) $display("WAVES request %0d: %0d, expected %0d", nreq, wave, ew); end
            whist[wave]++; extra += wave - 1;
            gn = 0; wave = 0; nreq++; g = '0;
        end
      end
    end
    initial begin
        for (int i = 1; i <= 12; i++) whist[i] = 0;
        repeat (4) @(posedge clk); rst_n = 1;
        wait (done);
        repeat (20) @(posedge clk);
        $display("XOR on the trace: %0d requests", nreq);
        for (int i = 1; i <= 12; i++)
            if (whist[i]) $display("  %0d wave%s: %0d requests (%.2f%%)", i, i > 1 ? "s" : " ",
                                   whist[i], 100.0 * whist[i] / nreq);
        $display("issue cycles %0d (requests + extra waves = %0d), cycles per request %.4f",
                 last_cyc - first_cyc + 1, nreq + extra, 1.0 * (last_cyc - first_cyc + 1) / nreq);
        $display("misplaced nodes %0d, errors %0d -> %0s", bad_place, err,
                 (err == 0 && bad_place == 0 && last_cyc - first_cyc + 1 == nreq + extra
                  && exp_set.size() == 0) ? "PASS" : "FAIL");
        $finish;
    end
`else
    salsa_fen_pull_top #(.W(W), .K(K), .B(B), .DW(DW)) dut (.clk, .rst_n, .q_valid, .q_is_write, .q_idx, .q_data, .q_ready,
        .iss_valid, .iss_write, .iss_bank_en, .iss_bank_set, .iss_reg_en, .iss_hi, .iss_data);
    salsa_output_writer #(.W(W), .K(K), .B(B)) wr (.clk, .rst_n, .iss_valid, .iss_write, .iss_bank_en, .iss_bank_set);
    initial begin
        repeat (4) @(posedge clk); rst_n = 1;
        wait (done);
        repeat (8) @(posedge clk);
        $finish;
    end
`endif
endmodule
